import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'builtin_music.dart';
import 'drama_playback.dart';
import 'drama_site_content.dart';
import 'drama_sites.dart';
import 'idj_runtime.dart';
import 'js_bridge.dart';
import 'source_registry.dart';

/// 洛雪（LX Music）自定义音源接入（2026-12-16 用户发
/// https://dl.xzju.com/pc/lx-music-source-v9.js 令接入音源）。
///
/// 洛雪音源脚本只负责取播放链接（musicUrl），不提供搜索/
/// 目录：脚本经 `lx.on(EVENT_NAMES.request)` 注册处理器，
/// 初始化时 `lx.send(EVENT_NAMES.inited, {sources})` 声明
/// 支持的平台（kw/kg/tx/wy/mg）与音质（128k/320k/flac/
/// flac24bit），取链时宿主传 `{action, source, info:{type,
/// musicInfo}}`。本文件在壳的 QuickJS 桥里重建洛雪宿主面
/// （lx.request/on/send、utils.crypto/buffer、currentScriptInfo、
/// env=mobile、version=2.0.0），脚本原文从用户给的地址下载
/// 并缓存（24 小时刷新、失败用旧缓存），不把脚本焊进包里，
/// 服务端下发配置更新时跟得上。
///
/// 搜索/目录仍走内置酷我+网易云（洛雪协议本就没有搜索），
/// 条目 id 编码平台（kw:/wy:），播放时先经洛雪脚本取链
/// （320k 优先、128k 兜底），脚本取不到再回落内置源直链，
/// 不比接入前更差。纯 Dart + 既有 QuickJS 桥，热补丁可带。
const String builtinMusicLxId = 'builtin_music_lx';
const String lxMusicScriptUrl = 'https://dl.xzju.com/pc/lx-music-source-v9.js';

const SourceEntry lxMusicEntry = SourceEntry(
  id: builtinMusicLxId,
  name: '洛雪音源',
  kind: SourceKind.builtinDrama,
  detail: '内置音乐源 · 洛雪取链',
  extra: {'contentType': 'music', 'builtin': true},
);

bool isLxMusicSite(String siteId) => siteId == builtinMusicLxId;

/// 脚本头部元数据（`/** @name ... @version ... */`）。
class LxScriptInfo {
  const LxScriptInfo({
    this.name = '',
    this.description = '',
    this.version = '',
    this.author = '',
    this.homepage = '',
  });

  final String name;
  final String description;
  final String version;
  final String author;
  final String homepage;

  Map<String, dynamic> toJson(String rawScript) => {
    'name': name,
    'description': description,
    'version': version,
    'author': author,
    'homepage': homepage,
    'rawScript': rawScript,
  };
}

LxScriptInfo parseLxScriptInfo(String script) {
  String field(String key) {
    final match = RegExp(r'@' + key + r'\s+([^\r\n*]+)').firstMatch(
      script.substring(0, script.length > 2048 ? 2048 : script.length),
    );
    return match?.group(1)?.trim() ?? '';
  }

  return LxScriptInfo(
    name: field('name'),
    description: field('description'),
    version: field('version'),
    author: field('author'),
    homepage: field('homepage'),
  );
}

/// 脚本形态校验：须是洛雪自定义源（头部 @name + 用到 lx
/// 宿主面），下载到错误页/截断文件时不进引擎、不覆盖缓存。
bool looksLikeLxScript(String script) {
  if (script.length < 512 || script.length > 4 * 1024 * 1024) return false;
  final info = parseLxScriptInfo(script);
  if (info.name.isEmpty) return false;
  return script.contains('lx') &&
      (script.contains('EVENT_NAMES') ||
          script.contains('inited') ||
          script.contains('musicUrl'));
}

typedef LxScriptLoader = Future<String> Function();
typedef LxEvalFn = Future<dynamic> Function(String script, int timeoutMs);

String? _cachedScript;
DateTime? _cachedAt;

/// 下载并缓存洛雪音源脚本。内存缓存 24 小时；落盘缓存同
/// 口径，下载失败回落落盘旧缓存，都没有才抛错。
Future<String> loadLxMusicScript({http.Client? client}) async {
  final now = DateTime.now();
  if (_cachedScript != null &&
      _cachedAt != null &&
      now.difference(_cachedAt!) < const Duration(hours: 24)) {
    return _cachedScript!;
  }
  File? cacheFile;
  try {
    final dir = await getApplicationSupportDirectory();
    cacheFile = File(p.join(dir.path, 'lx_music_source.js'));
    if (await cacheFile.exists()) {
      final stat = await cacheFile.stat();
      if (now.difference(stat.modified) < const Duration(hours: 24)) {
        final text = await cacheFile.readAsString();
        if (looksLikeLxScript(text)) {
          _cachedScript = text;
          _cachedAt = stat.modified;
          return text;
        }
      }
    }
  } catch (_) {
    cacheFile = null;
  }
  try {
    final response = await (client ?? http.Client())
        .get(
          Uri.parse(lxMusicScriptUrl),
          headers: const {'User-Agent': 'lx-music-mobile/2.0.0'},
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw StateError('洛雪音源脚本下载失败（${response.statusCode}）');
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (!looksLikeLxScript(text)) {
      throw StateError('洛雪音源脚本格式不对，已拒绝加载');
    }
    _cachedScript = text;
    _cachedAt = now;
    try {
      await cacheFile?.writeAsString(text, flush: true);
    } catch (_) {}
    return text;
  } catch (error) {
    // 下载失败用落盘旧缓存（哪怕过期），不让取链整路断掉。
    try {
      if (cacheFile != null && await cacheFile.exists()) {
        final text = await cacheFile.readAsString();
        if (looksLikeLxScript(text)) {
          _cachedScript = text;
          _cachedAt = now;
          return text;
        }
      }
    } catch (_) {}
    if (error is StateError) rethrow;
    throw StateError('洛雪音源脚本下载失败：$error');
  }
}

/// 组装一次洛雪取链驱动脚本：idj 垫片（宿主 request 捕获 +
/// md5/AES 底座）+ 洛雪宿主面垫片 + 音源脚本原文 + 驱动。
/// 结果经 setResult 回 JSON 信封 {ok, url, sources}。
String buildLxMusicDriverScript({
  required String script,
  required String source,
  required String quality,
  required Map<String, dynamic> musicInfo,
}) {
  final info = parseLxScriptInfo(script);
  return '''
var __idjDomains = [];
var __idjStorageAllowed = false;
var __idjStorage = {};
var __idjCaps = [];
$idjHostPrelude
${_lxHostPrelude(info.toJson(script))}
$script
;(async function () {
  try {
    for (var i = 0; i < 600 && !__lxInited && !__lxInitError; i++) {
      await new Promise(function (resolve) { setTimeout(resolve, 100); });
    }
    if (__lxInitError) throw __lxInitError;
    if (typeof __lxHandler !== 'function') {
      throw new Error('洛雪音源脚本没有注册取链处理器');
    }
    var result = await __lxHandler({
      action: 'musicUrl',
      source: ${jsonEncode(source)},
      info: {
        type: ${jsonEncode(quality)},
        musicInfo: ${jsonEncode(musicInfo)},
      },
    });
    var url = typeof result === 'string'
      ? result
      : String((result && result.url) || '');
    setResult(JSON.stringify({
      ok: !!url,
      url: url,
      error: url ? '' : '洛雪音源没有返回播放链接',
      sources: __lxInited ? (__lxInited.sources || null) : null,
    }));
  } catch (e) {
    setResult(JSON.stringify({
      ok: false,
      url: '',
      error: String((e && e.message) || e),
      sources: __lxInited ? (__lxInited.sources || null) : null,
    }));
  }
})();
''';
}

String _lxHostPrelude(Map<String, dynamic> scriptInfo) =>
    '''
var __lxHandler = null;
var __lxInited = null;
var __lxInitError = null;
(function () {
  var G = globalThis;

  /* 定时器：虚拟时钟泵（与 CatVod 垫片同口径）。宿主请求是
     同步阻塞的，真实等待没有意义；超过 5 秒的定时器在本轮
     求值内不触发，防脚本的超时竞速误杀正常回调。 */
  if (typeof G.setTimeout !== 'function') {
    var timerSeq = 1;
    var timers = {};
    var virtualNow = 0;
    var pumpQueued = false;
    function schedulePump() {
      if (pumpQueued) return;
      pumpQueued = true;
      Promise.resolve().then(function () {
        pumpQueued = false;
        var due = null;
        Object.keys(timers).forEach(function (id) {
          var t = timers[id];
          if (t.delay <= 5000 && (!due || t.fireAt < due.fireAt)) due = t;
        });
        if (!due) return;
        if (due.fireAt > virtualNow) virtualNow = due.fireAt;
        var batch = [];
        Object.keys(timers).forEach(function (id) {
          var t = timers[id];
          if (t.delay <= 5000 && t.fireAt <= virtualNow) batch.push(t);
        });
        batch.forEach(function (t) {
          if (t.interval) t.fireAt = virtualNow + Math.max(1, t.delay);
          else delete timers[t.id];
          try { t.fn.apply(null, t.args); } catch (e) {}
        });
        var more = false;
        Object.keys(timers).forEach(function (id) {
          if (timers[id].delay <= 5000) more = true;
        });
        if (more) schedulePump();
      });
    }
    G.setTimeout = function (fn, delay) {
      var id = timerSeq++;
      var d = Math.max(0, Number(delay) || 0);
      timers[id] = {
        id: id, fn: fn, delay: d, interval: false,
        fireAt: virtualNow + d,
        args: Array.prototype.slice.call(arguments, 2),
      };
      schedulePump();
      return id;
    };
    G.setInterval = function (fn, delay) {
      var id = timerSeq++;
      var d = Math.max(1, Number(delay) || 0);
      timers[id] = {
        id: id, fn: fn, delay: d, interval: true,
        fireAt: virtualNow + d,
        args: Array.prototype.slice.call(arguments, 2),
      };
      schedulePump();
      return id;
    };
    G.clearTimeout = function (id) { delete timers[id]; };
    G.clearInterval = G.clearTimeout;
  }
  if (typeof G.console === 'undefined') {
    var writeLog = function () {
      if (__idjNative.log) {
        try {
          __idjNative.log(
            Array.prototype.map.call(arguments, String).join(' '));
        } catch (e) {}
      }
    };
    G.console = {
      log: writeLog, info: writeLog, warn: writeLog, error: writeLog,
      debug: writeLog, group: function () {}, groupEnd: function () {},
    };
  }

  /* Buffer 形态：字节数组 + toString(encoding)，供
     utils.buffer / utils.crypto 回值用。 */
  function LxBuffer(bytes) {
    this.bytes = bytes || [];
    this.length = this.bytes.length;
    for (var i = 0; i < this.bytes.length; i++) this[i] = this.bytes[i];
  }
  LxBuffer.prototype.toString = function (encoding) {
    return __idjEncodeOutput(
      this.bytes, String(encoding || 'utf8').toLowerCase());
  };
  LxBuffer.prototype.slice = function (start, end) {
    return new LxBuffer(this.bytes.slice(start, end));
  };
  LxBuffer.prototype.subarray = LxBuffer.prototype.slice;
  LxBuffer.prototype.toJSON = function () {
    return { type: 'Buffer', data: this.bytes };
  };
  function bytesOf(value, encoding) {
    if (value === null || value === undefined) return [];
    if (value instanceof LxBuffer) return value.bytes.slice();
    if (Array.isArray(value)) {
      return value.map(function (b) { return b & 255; });
    }
    if (value instanceof ArrayBuffer) {
      return Array.prototype.slice.call(new Uint8Array(value));
    }
    if (ArrayBuffer.isView(value)) {
      return Array.prototype.slice.call(
        new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
    }
    if (value && Array.isArray(value.bytes)) return value.bytes.slice();
    if (value && Array.isArray(value.data)) return value.data.slice();
    return __idjDecodeInput(
      String(value), String(encoding || 'utf8').toLowerCase());
  }
  LxBuffer.from = function (value, encoding) {
    return new LxBuffer(bytesOf(value, encoding));
  };
  LxBuffer.alloc = function (size, fill) {
    var out = [];
    for (var i = 0; i < size; i++) {
      out.push(typeof fill === 'number' ? fill & 255 : 0);
    }
    return new LxBuffer(out);
  };
  LxBuffer.concat = function (list) {
    var out = [];
    (list || []).forEach(function (buf) { out = out.concat(bytesOf(buf)); });
    return new LxBuffer(out);
  };
  LxBuffer.isBuffer = function (value) { return value instanceof LxBuffer; };

  function encodeForm(data) {
    var parts = [];
    Object.keys(data || {}).forEach(function (key) {
      var value = data[key];
      if (value === undefined || value === null) return;
      parts.push(encodeURIComponent(key) + '=' +
        encodeURIComponent(String(value)));
    });
    return parts.join('&');
  }

  /* lx.request：走原生信封通道拿状态码/响应头/正文，回调
     形状与洛雪一致 (err, resp, body)，body 能解析 JSON 就
     给对象。宿主请求同步阻塞，回调排微任务保持异步口径。 */
  function lxRequest(url, options, callback) {
    if (typeof options === 'function') {
      callback = options;
      options = {};
    }
    options = options || {};
    var method = String(options.method || 'get').toUpperCase();
    var headers = {};
    Object.keys(options.headers || {}).forEach(function (key) {
      headers[key] = String(options.headers[key]);
    });
    var data = options.body !== undefined ? options.body
      : (options.form !== undefined ? options.form : options.formData);
    var bodyText = '';
    var bodyBase64 = '';
    var target = String(url || '');
    if (data !== undefined && data !== null) {
      var contentType = '';
      Object.keys(headers).forEach(function (key) {
        if (key.toLowerCase() === 'content-type') contentType = headers[key];
      });
      if (typeof data === 'string') {
        bodyText = data;
      } else if (data instanceof LxBuffer || ArrayBuffer.isView(data) ||
          data instanceof ArrayBuffer) {
        bodyBase64 = __idjBytesToB64(bytesOf(data));
      } else if (contentType.indexOf('application/json') >= 0) {
        bodyText = JSON.stringify(data);
      } else if (method === 'GET' || method === 'HEAD') {
        var query = encodeForm(data);
        if (query) {
          target += (target.indexOf('?') >= 0 ? '&' : '?') + query;
        }
      } else {
        bodyText = encodeForm(data);
        if (!contentType) {
          headers['Content-Type'] = 'application/x-www-form-urlencoded';
        }
      }
    }
    var cancelled = false;
    var envelope = null;
    var failure = null;
    try {
      if (!__idjNative.request) throw new Error('宿主网络通道不可用');
      var request = {
        url: target,
        method: method,
        headers: headers,
        __hopeEnvelope: 1,
        timeoutMs: (typeof options.timeout === 'number' && options.timeout > 0)
          ? Math.min(options.timeout, 60000) : 20000,
        binary: options.binary === true,
      };
      if (bodyBase64) request.bodyBase64 = bodyBase64;
      else if (bodyText) request.body = bodyText;
      var raw = __idjNative.request(request);
      try { envelope = JSON.parse(raw); } catch (e) { envelope = null; }
      if (!envelope || envelope.ok !== true) {
        failure = new Error(
          (envelope && envelope.error) || '网络请求失败：' + target);
      }
    } catch (e) {
      failure = e;
    }
    Promise.resolve().then(function () {
      if (cancelled || typeof callback !== 'function') return;
      if (failure) {
        callback.call(G.lx, failure, null, null);
        return;
      }
      var body = envelope.body || '';
      try { body = JSON.parse(body); } catch (e) {}
      callback.call(G.lx, null, {
        statusCode: envelope.status || 0,
        statusMessage: '',
        headers: envelope.headers || {},
        body: body,
        raw: new LxBuffer(__idjStrToBytes(envelope.body || '')),
        bytes: (envelope.body || '').length,
      }, body);
    });
    return function () { cancelled = true; };
  }

  var lx = {
    EVENT_NAMES: {
      request: 'request', inited: 'inited', updateAlert: 'updateAlert',
    },
    version: '2.0.0',
    env: 'mobile',
    currentScriptInfo: ${jsonEncode(scriptInfo)},
    request: lxRequest,
    on: function (eventName, handler) {
      if (eventName !== 'request') {
        return Promise.reject(
          new Error('The event is not supported: ' + eventName));
      }
      __lxHandler = handler;
      return Promise.resolve();
    },
    send: function (eventName, data) {
      if (eventName === 'inited') {
        if (__lxInited) {
          return Promise.reject(new Error('Script is inited'));
        }
        __lxInited = data || {};
        return Promise.resolve();
      }
      if (eventName === 'updateAlert') return Promise.resolve();
      return Promise.reject(
        new Error('The event is not supported: ' + eventName));
    },
    utils: {
      crypto: {
        md5: function (str) {
          return __idjBytesToHex(__idjMd5Bytes(__idjStrToBytes(String(str))));
        },
        randomBytes: function (size) {
          var out = [];
          for (var i = 0; i < size; i++) {
            out.push(Math.floor(Math.random() * 256));
          }
          return new LxBuffer(out);
        },
        aesEncrypt: function (buffer, mode, key, iv) {
          var modeText = String(mode || 'aes-128-cbc').toLowerCase();
          var hex = __idjAesRun(__idjBytesToHex(bytesOf(buffer)), {
            mode: modeText.indexOf('ecb') >= 0 ? 'ecb' : 'cbc',
            key: __idjBytesToHex(bytesOf(key)),
            keyEncoding: 'hex',
            iv: __idjBytesToHex(bytesOf(iv)),
            ivEncoding: 'hex',
            inputEncoding: 'hex',
            outputEncoding: 'hex',
          }, true);
          return new LxBuffer(__idjHexToBytes(hex));
        },
        rsaEncrypt: function () {
          throw new Error('当前引擎不支持 RSA 加密');
        },
      },
      buffer: {
        from: function (value, encoding) {
          return new LxBuffer(bytesOf(value, encoding));
        },
        bufToString: function (buf, format) {
          if (typeof buf === 'string') return buf;
          return __idjEncodeOutput(
            bytesOf(buf), String(format || 'utf8').toLowerCase());
        },
      },
      zlib: {
        inflate: function () {
          return Promise.reject(new Error('当前引擎不支持 zlib 解压'));
        },
        deflate: function () {
          return Promise.reject(new Error('当前引擎不支持 zlib 压缩'));
        },
      },
    },
  };
  G.lx = lx;
})();
''';

/// 经洛雪脚本取一首歌的播放链接。脚本声明不支持的平台/
/// 音质、返回非 http 链接，一律抛错由调用方兜底。
Future<String> resolveLxMusicUrl({
  required String script,
  required String source,
  required String quality,
  required Map<String, dynamic> musicInfo,
  LxEvalFn? evalFn,
}) async {
  final driver = buildLxMusicDriverScript(
    script: script,
    source: source,
    quality: quality,
    musicInfo: musicInfo,
  );
  final evaluate = evalFn ?? JsBridge.evalRaw;
  final raw = await evaluate(driver, 60000);
  Map<String, dynamic> envelope;
  if (raw is String) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) throw StateError('洛雪音源返回格式错误');
    envelope = Map<String, dynamic>.from(decoded);
  } else if (raw is Map) {
    envelope = Map<String, dynamic>.from(raw);
  } else {
    throw StateError('洛雪音源返回格式错误');
  }
  final url = '${envelope['url'] ?? ''}'.trim();
  if (envelope['ok'] != true || !url.startsWith('http')) {
    final error = '${envelope['error'] ?? ''}'.trim();
    throw StateError(error.isEmpty ? '洛雪音源取不到播放链接' : error);
  }
  return url;
}

/// 洛雪音源客户端：目录/搜索走内置酷我+网易云，条目 id
/// 编码平台（kw:/wy:）；播放先经洛雪脚本取链，失败回落
/// 内置源直链。
class LxMusicClient extends DramaSiteContentClient {
  LxMusicClient({
    BuiltinMusicFetcher? fetcher,
    LxScriptLoader? scriptLoader,
    LxEvalFn? evalFn,
  }) : _kuwo = BuiltinMusicClient(builtinMusicKuwoId, fetcher: fetcher),
       _netease = BuiltinMusicClient(builtinMusicNeteaseId, fetcher: fetcher),
       _scriptLoader = scriptLoader ?? loadLxMusicScript,
       _evalFn = evalFn;

  final BuiltinMusicClient _kuwo;
  final BuiltinMusicClient _netease;
  final LxScriptLoader _scriptLoader;
  final LxEvalFn? _evalFn;

  static const _neteaseCategory = 'wy_hot';

  DramaSiteItem _encode(String platform, DramaSiteItem item) => DramaSiteItem(
    id: '$platform:${item.id}',
    title: item.title,
    cover: item.cover,
    remark: item.remark,
    category: '音乐',
  );

  @override
  Future<List<DramaSiteCategory>> categories() async => [
    ...await _kuwo.categories(),
    const DramaSiteCategory(_neteaseCategory, '网易云热歌'),
  ];

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async {
    if (categoryId == _neteaseCategory) {
      final result = await _netease.catalog('hot', page);
      return DramaSiteCatalogPage(
        items: [for (final item in result.items) _encode('wy', item)],
        hasMore: result.hasMore,
      );
    }
    final result = await _kuwo.catalog(categoryId, page);
    return DramaSiteCatalogPage(
      items: [for (final item in result.items) _encode('kw', item)],
      hasMore: result.hasMore,
    );
  }

  @override
  Future<List<DramaSiteItem>> search(String query) async {
    final results = await Future.wait([
      _kuwo.search(query).catchError((_) => const <DramaSiteItem>[]),
      _netease.search(query).catchError((_) => const <DramaSiteItem>[]),
    ]);
    return [
      for (final item in results[0]) _encode('kw', item),
      for (final item in results[1]) _encode('wy', item),
    ];
  }

  @override
  Future<DramaSiteDetail> detail(String seriesId) async => DramaSiteDetail(
    id: seriesId,
    title: '音乐',
    cover: '',
    episodes: [DramaSiteEpisode(videoId: seriesId, title: '播放')],
  );

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async {
    final rawId = episode.videoId.trim();
    final split = rawId.indexOf(':');
    final platform = split > 0 ? rawId.substring(0, split) : 'kw';
    final songId = split > 0 ? rawId.substring(split + 1) : rawId;
    if (songId.isEmpty) throw StateError('歌曲 id 为空');
    final musicInfo = <String, dynamic>{
      'name': episode.title,
      'singer': '',
      'source': platform,
      'songmid': songId,
      'albumName': '',
      'albumId': '',
      'interval': '',
      'img': '',
      'types': [
        {'type': '128k'},
        {'type': '320k'},
      ],
      '_types': {
        '128k': {'type': '128k'},
        '320k': {'type': '320k'},
      },
      'typeUrl': <String, dynamic>{},
    };
    Object? lastError;
    try {
      final script = await _scriptLoader();
      for (final quality in const ['320k', '128k']) {
        try {
          final url = await resolveLxMusicUrl(
            script: script,
            source: platform,
            quality: quality,
            musicInfo: musicInfo,
            evalFn: _evalFn,
          );
          // 酷我直链真网实测无头 Range 206 可播，不带头表
          // 直达播放器绕开本地代理（2026-12-16 用户真机报
          // 酷我不能播放，带头进代理是嫌疑链）；网易云带
          // Referer/UA 过头信息代理防防盗链。
          if (platform == 'kw') return DramaPlaySource(url: url);
          return DramaPlaySource(
            url: url,
            headers: {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
              'Referer': platform == 'wy'
                  ? 'https://music.163.com/'
                  : 'https://www.kuwo.cn/',
            },
          );
        } catch (error) {
          lastError = error;
        }
      }
    } catch (error) {
      lastError = error;
    }
    // 洛雪取不到就回落内置源直链，不比接入前更差；两边都
    // 失败时把洛雪的错误带出来，用户能分清是哪边的问题。
    try {
      final fallback = platform == 'wy' ? _netease : _kuwo;
      return await fallback.playSource(
        DramaSiteEpisode(videoId: songId, title: episode.title),
      );
    } catch (_) {
      throw StateError('洛雪音源取链失败：$lastError');
    }
  }
}
