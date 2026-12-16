import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'drama_playback.dart';
import 'drama_site_content.dart';
import 'drama_sites.dart';
import 'lx_music_source.dart';
import 'source_registry.dart';

/// 内置音乐源（2026-12-16 用户令「内置打补丁」：音乐页只有
/// 本地歌曲、没有在线源）。
///
/// 纯 Dart 实现、随热补丁下发，不依赖插件市场安装，也不
/// 内置麦动 KTV 的第三方曲库/取歌协议。两家都是公开网页
/// 接口：酷我搜索接口 + 网页播放地址接口、网易云搜索接口
/// + 官方外链播放地址。分类用热词目录（热歌/新歌/经典/
/// 抖音热歌/粤语/英文），目录与搜索同走搜索接口翻页。
/// 取不到播放地址时如实抛错，不编造链接。另有洛雪音源
/// （用户 2026-12-16 发脚本地址令接入）：搜索/目录同走
/// 酷我+网易云，播放经洛雪脚本取链，见 lx_music_source.dart。
const String builtinMusicKuwoId = 'builtin_music_kuwo';
const String builtinMusicNeteaseId = 'builtin_music_netease';

const List<SourceEntry> builtinMusicEntries = [
  SourceEntry(
    id: builtinMusicKuwoId,
    name: '酷我音乐',
    kind: SourceKind.builtinDrama,
    detail: '内置音乐源',
    extra: {'contentType': 'music', 'builtin': true},
  ),
  SourceEntry(
    id: builtinMusicNeteaseId,
    name: '网易云音乐',
    kind: SourceKind.builtinDrama,
    detail: '内置音乐源',
    extra: {'contentType': 'music', 'builtin': true},
  ),
  lxMusicEntry,
];

bool isBuiltinMusicSite(String siteId) =>
    siteId == builtinMusicKuwoId ||
    siteId == builtinMusicNeteaseId ||
    isLxMusicSite(siteId);

typedef BuiltinMusicFetcher =
    Future<String> Function(Uri uri, Map<String, String> headers);

DramaSiteContentClient? builtinMusicClientFor(
  String siteId, {
  BuiltinMusicFetcher? fetcher,
}) {
  if (!isBuiltinMusicSite(siteId)) return null;
  if (isLxMusicSite(siteId)) return LxMusicClient(fetcher: fetcher);
  return BuiltinMusicClient(siteId, fetcher: fetcher);
}

const List<({String id, String name, String keyword})> _categories = [
  (id: 'hot', name: '热歌', keyword: '热门歌曲'),
  (id: 'new', name: '新歌', keyword: '新歌'),
  (id: 'classic', name: '经典老歌', keyword: '经典老歌'),
  (id: 'douyin', name: '抖音热歌', keyword: '抖音热歌'),
  (id: 'cantonese', name: '粤语经典', keyword: '粤语经典'),
  (id: 'english', name: '英文歌曲', keyword: '英文歌曲'),
];

String _unescape(String value) => value
    .replaceAll(r"\'", "'")
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&nbsp;', ' ')
    .trim();

/// 酷我搜索接口回的是单引号伪 JSON，不能 jsonDecode；
/// 按字段逐条抽取，缺歌名或 id 的条目丢弃。
List<DramaSiteItem> parseKuwoSearch(String body) {
  final items = <DramaSiteItem>[];
  final seen = <String>{};
  // 每首歌一条 abslist 对象，以 MUSICRID 为锚切段。
  final anchors = RegExp(r"'MUSICRID':'([^']*)'").allMatches(body).toList();
  String field(String segment, String key) {
    final match = RegExp("'$key':'([^']*)'").firstMatch(segment);
    return match == null ? '' : _unescape(match.group(1)!);
  }

  for (var i = 0; i < anchors.length; i++) {
    final start = anchors[i].start;
    final end = i + 1 < anchors.length ? anchors[i + 1].start : body.length;
    // 段首往前找本条对象开头，歌名/歌手字段在 MUSICRID 前后都有。
    final objStart = body.lastIndexOf("{'", start);
    final segment = body.substring(objStart < 0 ? start : objStart, end);
    final rid = anchors[i].group(1)!.replaceFirst('MUSIC_', '').trim();
    final title = field(segment, 'SONGNAME');
    if (rid.isEmpty || title.isEmpty || !seen.add(rid)) continue;
    final artist = field(segment, 'ARTIST');
    final album = field(segment, 'ALBUM');
    var cover = field(segment, 'web_albumpic_short');
    if (cover.isNotEmpty && !cover.startsWith('http')) {
      cover = 'https://img1.kuwo.cn/star/albumcover/$cover';
    }
    items.add(
      DramaSiteItem(
        id: rid,
        title: title,
        cover: cover,
        remark: [artist, album].where((e) => e.isNotEmpty).join(' · '),
        category: '音乐',
      ),
    );
  }
  return items;
}

List<DramaSiteItem> parseNeteaseSearch(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final result = decoded['result'];
  if (result is! Map) return const [];
  final songs = result['songs'];
  if (songs is! List) return const [];
  final items = <DramaSiteItem>[];
  for (final song in songs) {
    if (song is! Map) continue;
    final id = '${song['id'] ?? ''}'.trim();
    final title = '${song['name'] ?? ''}'.trim();
    if (id.isEmpty || title.isEmpty) continue;
    final artists = <String>[];
    final rawArtists = song['artists'] ?? song['ar'];
    if (rawArtists is List) {
      for (final artist in rawArtists) {
        if (artist is Map) {
          final name = '${artist['name'] ?? ''}'.trim();
          if (name.isNotEmpty) artists.add(name);
        }
      }
    }
    var cover = '';
    final album = song['album'] ?? song['al'];
    if (album is Map) cover = '${album['picUrl'] ?? ''}'.trim();
    items.add(
      DramaSiteItem(
        id: id,
        title: title,
        cover: cover,
        remark: artists.join(' / '),
        category: '音乐',
      ),
    );
  }
  return items;
}

/// 酷我网页播放地址接口：`{"code":200,"data":{"url":"..."}}`。
String parseKuwoPlayUrl(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map) {
      final data = decoded['data'];
      if (data is Map) {
        final url = '${data['url'] ?? ''}'.trim();
        if (url.startsWith('http')) return url;
      }
    }
  } catch (_) {
    // 非 JSON 时下面按纯文本直链兜底。
  }
  final text = body.trim();
  return text.startsWith('http') ? text.split(RegExp(r'\s')).first : '';
}

/// 内置源歌词原文（LRC）。网易云走官方歌词接口、酷我走
/// 移动页歌词接口，洛雪条目 id 带 kw:/wy: 前缀同路。
/// 取不到回空串，播放页不显示歌词区，不编造歌词。
Future<String> fetchBuiltinMusicLyrics(
  String siteId,
  String itemId, {
  BuiltinMusicFetcher? fetcher,
}) async {
  final fetch = fetcher ?? BuiltinMusicClient._defaultFetch;
  var platform = siteId;
  var id = itemId.trim();
  if (id.startsWith('kw:')) {
    platform = builtinMusicKuwoId;
    id = id.substring(3);
  } else if (id.startsWith('wy:')) {
    platform = builtinMusicNeteaseId;
    id = id.substring(3);
  }
  if (id.isEmpty) return '';
  try {
    if (platform == builtinMusicNeteaseId) {
      final uri = Uri.parse(
        'https://music.163.com/api/song/lyric',
      ).replace(queryParameters: {'id': id, 'lv': '1', 'kv': '1', 'tv': '-1'});
      final decoded = jsonDecode(
        await fetch(uri, const {
          'User-Agent': BuiltinMusicClient._ua,
          'Referer': 'https://music.163.com/',
        }),
      );
      if (decoded is Map) {
        final lrc = decoded['lrc'];
        if (lrc is Map) return '${lrc['lyric'] ?? ''}';
      }
      return '';
    }
    if (platform == builtinMusicKuwoId || isLxMusicSite(platform)) {
      final uri = Uri.parse(
        'https://m.kuwo.cn/newh5/singles/songinfoandlrc',
      ).replace(queryParameters: {'musicId': id});
      final decoded = jsonDecode(
        await fetch(uri, const {
          'User-Agent': BuiltinMusicClient._ua,
          'Referer': 'https://m.kuwo.cn/',
        }),
      );
      if (decoded is Map) {
        final data = decoded['data'];
        if (data is Map && data['lrclist'] is List) {
          final buffer = StringBuffer();
          for (final row in data['lrclist'] as List) {
            if (row is! Map) continue;
            final seconds = double.tryParse('${row['time'] ?? ''}') ?? -1;
            final text = '${row['lineLyric'] ?? ''}'.trim();
            if (seconds < 0 || text.isEmpty) continue;
            final total = (seconds * 1000).round();
            final mm = (total ~/ 60000).toString().padLeft(2, '0');
            final ss = ((total % 60000) ~/ 1000).toString().padLeft(2, '0');
            final ms = (total % 1000).toString().padLeft(3, '0');
            buffer.writeln('[$mm:$ss.$ms]$text');
          }
          return buffer.toString();
        }
      }
    }
  } catch (_) {
    return '';
  }
  return '';
}

class BuiltinMusicClient extends DramaSiteContentClient {
  BuiltinMusicClient(
    this.siteId, {
    BuiltinMusicFetcher? fetcher,
    this._allowCrossFallback = true,
  }) : _fetcher = fetcher ?? _defaultFetch;

  final String siteId;
  final BuiltinMusicFetcher _fetcher;

  /// 跨源同名兜底只许一层：酷我兜网易云、网易云兜酷我，
  /// 兜底客户端关掉再兜底，防两边互兜死循环。
  final bool _allowCrossFallback;

  bool get _isKuwo => siteId == builtinMusicKuwoId;

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';

  static Future<String> _defaultFetch(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final response = await http
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('音乐源请求失败（${response.statusCode}）');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  Map<String, String> get _headers => {
    'User-Agent': _ua,
    'Referer': _isKuwo ? 'https://www.kuwo.cn/' : 'https://music.163.com/',
  };

  @override
  Future<List<DramaSiteCategory>> categories() async => [
    for (final category in _categories)
      DramaSiteCategory(category.id, category.name),
  ];

  Future<List<DramaSiteItem>> _searchPage(String keyword, int page) async {
    final pn = page < 1 ? 0 : page - 1;
    if (_isKuwo) {
      final uri = Uri.parse('http://search.kuwo.cn/r.s').replace(
        queryParameters: {
          'all': keyword,
          'ft': 'music',
          'itemset': 'web_2013',
          'client': 'kt',
          'pn': '$pn',
          'rn': '30',
          'rformat': 'json',
          'encoding': 'utf8',
        },
      );
      return parseKuwoSearch(await _fetcher(uri, _headers));
    }
    // /api/search/get/web 现回加密字符串 result（2026-12-16
    // 真网实测），明文端点是 /api/search/get。
    final uri = Uri.parse('https://music.163.com/api/search/get').replace(
      queryParameters: {
        's': keyword,
        'type': '1',
        'offset': '${pn * 30}',
        'limit': '30',
      },
    );
    return parseNeteaseSearch(await _fetcher(uri, _headers));
  }

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async {
    final category = _categories.where((e) => e.id == categoryId).firstOrNull;
    final items = await _searchPage(category?.keyword ?? '热门歌曲', page);
    return DramaSiteCatalogPage(items: items, hasMore: items.length >= 30);
  }

  @override
  Future<List<DramaSiteItem>> search(String query) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return const [];
    return _searchPage(keyword, 1);
  }

  @override
  Future<DramaSiteDetail> detail(String seriesId) async => DramaSiteDetail(
    id: seriesId,
    title: '音乐',
    cover: '',
    episodes: [DramaSiteEpisode(videoId: seriesId, title: '播放')],
  );

  /// 网易云播放接口回 `data[0].url`，无版权歌回 null+code404。
  /// 官方外链 outer/url 现跳 404 网页（2026-12-16 真网实测
  /// 「爱你」297710），原样进播放器恒播放出错，不能再用。
  static String parseNeteasePlayUrl(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['data'] is List) {
        for (final row in decoded['data'] as List) {
          if (row is Map) {
            final url = '${row['url'] ?? ''}'.trim();
            if (url.startsWith('http')) return url;
          }
        }
      }
    } catch (_) {}
    return '';
  }

  Future<DramaPlaySource> _neteasePlaySource(DramaSiteEpisode episode) async {
    final id = episode.videoId.trim();
    var url = '';
    try {
      final uri =
          Uri.parse(
            'https://music.163.com/api/song/enhance/player/url/v1',
          ).replace(
            queryParameters: {
              'ids': '[$id]',
              'level': 'standard',
              'encodeType': 'mp3',
            },
          );
      url = parseNeteasePlayUrl(await _fetcher(uri, _headers));
    } catch (_) {
      url = '';
    }
    if (url.isNotEmpty) return DramaPlaySource(url: url, headers: _headers);
    // 网易云无版权时按歌名去酷我找同名歌兜底，能播优先；
    // 只认歌名完全一致（去空白），不对名不乱播别的歌。
    final title = episode.title.trim();
    if (_allowCrossFallback &&
        title.isNotEmpty &&
        title != '播放' &&
        title != '音乐') {
      try {
        final kuwo = BuiltinMusicClient(
          builtinMusicKuwoId,
          fetcher: _fetcher,
          allowCrossFallback: false,
        );
        final found = await kuwo.search(title);
        String norm(String s) => s.replaceAll(RegExp(r'\s+'), '');
        final match = found
            .where((item) => norm(item.title) == norm(title))
            .firstOrNull;
        if (match != null) {
          return await kuwo.playSource(
            DramaSiteEpisode(videoId: match.id, title: match.title),
          );
        }
      } catch (_) {}
    }
    throw StateError('网易云这首歌暂无可播地址（版权限制），换酷我或洛雪音源试试');
  }

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async {
    final id = episode.videoId.trim();
    if (id.isEmpty) throw StateError('歌曲 id 为空');
    if (!_isKuwo) return _neteasePlaySource(episode);
    // 转换接口 response=url 回纯文本 https 直链（2026-12-16
    // 真网实测 Range 206、无 Referer 可播）；response=res 回
    // 的是 mp3 字节流本身，按文本解析恒为空。网页 playUrl
    // 接口无 csrf 恒回 illegal，只作兜底。
    // 补丁2 后用户真机仍报酷我不能播放：取链走 http 明文、
    // 直链又带 Referer/UA 头表进本地代理（代理注册先 HEAD+
    // Range 探测签名直链、再流式转发），任一环在卓易通里
    // 断掉都报播放出错。改全程 https 取链，直链不带头表
    // 直达播放器（真网实测无头 Range 206 audio/mpeg），
    // 绕开本地代理；酷我两路都取不到再网易云同名兜底。
    var url = '';
    Object? lastError;
    try {
      final convert = Uri.parse('https://antiserver.kuwo.cn/anti.s').replace(
        queryParameters: {
          'format': 'mp3',
          'rid': 'MUSIC_$id',
          'type': 'convert_url',
          'response': 'url',
        },
      );
      url = parseKuwoPlayUrl(await _fetcher(convert, _headers));
    } catch (error) {
      lastError = error;
      url = '';
    }
    if (url.isEmpty) {
      try {
        final uri = Uri.parse('https://www.kuwo.cn/api/v1/www/music/playUrl')
            .replace(
              queryParameters: {'mid': id, 'type': 'music', 'httpsStatus': '1'},
            );
        url = parseKuwoPlayUrl(await _fetcher(uri, _headers));
      } catch (error) {
        lastError = error;
        url = '';
      }
    }
    if (url.isNotEmpty) {
      // 不带 headers：_proxyIfNeeded 见空头表原样放行，
      // 原生播放器直取 https mp3，不进本地代理。
      return DramaPlaySource(url: url);
    }
    final title = episode.title.trim();
    if (_allowCrossFallback &&
        title.isNotEmpty &&
        title != '播放' &&
        title != '音乐') {
      try {
        final netease = BuiltinMusicClient(
          builtinMusicNeteaseId,
          fetcher: _fetcher,
          allowCrossFallback: false,
        );
        final found = await netease.search(title);
        String norm(String s) => s.replaceAll(RegExp(r'\s+'), '');
        final match = found
            .where((item) => norm(item.title) == norm(title))
            .firstOrNull;
        if (match != null) {
          return await netease.playSource(
            DramaSiteEpisode(videoId: match.id, title: match.title),
          );
        }
      } catch (_) {}
    }
    throw StateError(
      lastError == null
          ? '酷我这首歌取不到播放地址，换网易云或洛雪音源试试'
          : '酷我取播放地址失败（$lastError），换网易云或洛雪音源试试',
    );
  }
}
