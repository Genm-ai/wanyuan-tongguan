import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_music.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/lx_music_source.dart';

const _fakeScript = '''
/*!
 * @name 独家音源
 * @description 测试脚本
 * @version 9
 * @author w
 */
const { EVENT_NAMES, on, send } = globalThis.lx
on(EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') throw new Error('action not supported')
  return 'https://example.com/' + source + '/' + info.musicInfo.songmid +
    '/' + info.type + '.mp3'
})
send(EVENT_NAMES.inited, {
  status: true,
  sources: {
    kw: { name: 'kw', type: 'music', actions: ['musicUrl'],
      qualitys: ['128k', '320k', 'flac', 'flac24bit'] },
    wy: { name: 'wy', type: 'music', actions: ['musicUrl'],
      qualitys: ['128k', '320k'] },
  },
})
''';

void main() {
  test('脚本头部元数据解析与形态校验', () {
    final info = parseLxScriptInfo(_fakeScript);
    expect(info.name, '独家音源');
    expect(info.version, '9');
    expect(info.author, 'w');
    expect(looksLikeLxScript(_fakeScript.padRight(600, ' ')), isTrue);
    expect(looksLikeLxScript('<html>404</html>'), isFalse);
    expect(looksLikeLxScript(''), isFalse);
  });

  test('驱动脚本带洛雪宿主面与取链载荷', () {
    final driver = buildLxMusicDriverScript(
      script: _fakeScript,
      source: 'kw',
      quality: '320k',
      musicInfo: const {'name': '晴天', 'songmid': '42', 'source': 'kw'},
    );
    expect(driver, contains("env: 'mobile'"));
    expect(driver, contains("version: '2.0.0'"));
    expect(driver, contains('EVENT_NAMES'));
    expect(driver, contains('currentScriptInfo'));
    expect(driver, contains('"独家音源"'));
    expect(driver, contains("action: 'musicUrl'"));
    expect(driver, contains('"kw"'));
    expect(driver, contains('"320k"'));
    expect(driver, contains('"songmid":"42"'));
    // 脚本原文整段进驱动，不改写。
    expect(driver, contains('on(EVENT_NAMES.request'));
  });

  test('取链解析信封回 url，失败抛脚本错误', () async {
    final url = await resolveLxMusicUrl(
      script: _fakeScript,
      source: 'kw',
      quality: '320k',
      musicInfo: const {'songmid': '42'},
      evalFn: (script, timeoutMs) async => jsonEncode({
        'ok': true,
        'url': 'https://example.com/kw/42/320k.mp3',
        'sources': {
          'kw': {
            'qualitys': ['128k', '320k'],
          },
        },
      }),
    );
    expect(url, 'https://example.com/kw/42/320k.mp3');

    await expectLater(
      resolveLxMusicUrl(
        script: _fakeScript,
        source: 'kw',
        quality: '320k',
        musicInfo: const {'songmid': '42'},
        evalFn: (script, timeoutMs) async => jsonEncode({
          'ok': false,
          'url': '',
          'error': 'get music url failed',
        }),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('get music url failed'),
        ),
      ),
    );
  });

  test('洛雪客户端目录编码平台，播放经脚本取链', () async {
    final evalScripts = <String>[];
    final client = LxMusicClient(
      fetcher: (uri, headers) async {
        if (uri.host.contains('kuwo')) {
          return "{'abslist':[{'ARTIST':'周杰伦','MUSICRID':'MUSIC_42',"
              "'SONGNAME':'晴天','web_albumpic_short':''}]}";
        }
        return '{"result":{"songs":[{"id":99,"name":"晴天",'
            '"artists":[{"name":"周杰伦"}],"album":{"picUrl":""}}]}}';
      },
      scriptLoader: () async => _fakeScript,
      evalFn: (script, timeoutMs) async {
        evalScripts.add(script);
        return jsonEncode({'ok': true, 'url': 'https://example.com/lx.mp3'});
      },
    );
    final categories = await client.categories();
    expect(categories.map((c) => c.name), contains('网易云热歌'));
    final page = await client.catalog('hot', 1);
    expect(page.items.single.id, 'kw:42');
    final wyPage = await client.catalog('wy_hot', 1);
    expect(wyPage.items.single.id, 'wy:99');
    final found = await client.search('晴天');
    expect(found.map((e) => e.id), containsAll(['kw:42', 'wy:99']));

    final source = await client.playSource(
      const DramaSiteEpisode(videoId: 'kw:42', title: '晴天'),
    );
    expect(source.url, 'https://example.com/lx.mp3');
    expect(evalScripts.single, contains('"songmid":"42"'));
    expect(evalScripts.single, contains('"320k"'));
  });

  test('洛雪取链失败回落内置源直链', () async {
    final client = LxMusicClient(
      fetcher: (uri, headers) async {
        if (uri.path.contains('playUrl')) {
          return '{"code":200,"data":{"url":"https://example.com/kuwo.mp3"}}';
        }
        return '{}';
      },
      scriptLoader: () async => _fakeScript,
      evalFn: (script, timeoutMs) async =>
          jsonEncode({'ok': false, 'url': '', 'error': 'get music url failed'}),
    );
    final source = await client.playSource(
      const DramaSiteEpisode(videoId: 'kw:42', title: '晴天'),
    );
    expect(source.url, 'https://example.com/kuwo.mp3');
  });

  test('洛雪条目恒在内置音乐源里', () {
    expect(builtinMusicEntries.map((e) => e.id), contains(builtinMusicLxId));
    expect(isBuiltinMusicSite(builtinMusicLxId), isTrue);
    expect(builtinMusicClientFor(builtinMusicLxId), isA<LxMusicClient>());
    expect(lxMusicScriptUrl, 'https://dl.xzju.com/pc/lx-music-source-v9.js');
  });
}
