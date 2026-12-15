import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/drama_playback.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/drama_site_play.dart';
import 'package:fqapp/services/engine_site_content.dart';
import 'package:fqapp/services/local_media_proxy.dart';
import 'package:fqapp/services/shell_proxy_url.dart';

/// 导入 py 播放定根（2026-12-15 用户刚导入的 py 详情有集、播放报
/// 「获取播放地址失败」）：playerContent 回的不是裸 http 直链时，
/// 旧播放映射原样放行，内联播放器形态检查（只认 http/https）判死。
class _FakePyClient extends DramaSiteContentClient
    implements LocalProxyCapable {
  Uri? lastProxyUri;

  @override
  Future<List<DramaSiteCategory>> categories() async => const [];

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async =>
      const DramaSiteCatalogPage(items: [], hasMore: false);

  @override
  Future<DramaSiteDetail> detail(String seriesId) => throw UnimplementedError();

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) =>
      throw UnimplementedError();

  @override
  Future<LocalProxyResponse?> localProxy(Uri uri) async {
    lastProxyUri = uri;
    return LocalProxyResponse(
      status: 200,
      mime: 'application/vnd.apple.mpegurl',
      body: utf8.encode('#EXTM3U\n#EXTINF:10,\nseg0.ts\n'),
    );
  }
}

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  setUp(() {
    // 本批要真打回环代理验转接：测试绑定的假 HttpClient（恒 400）
    // 换回真实现（同 local_media_proxy_test 的口径）。
    HttpOverrides.global = _RealHttpOverrides();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    LocalMediaProxy.instance.debugResetForTest();
  });

  test('proxy:// 播放地址转本站 localProxy 会话并真能取流', () async {
    final client = _FakePyClient();
    final mapped = await mapSitePlaySource(
      client,
      const DramaPlaySource(
        url:
            'proxy://do=py&siteKey=imported1&u=https%3A%2F%2Fcdn.example.com%2Fv.m3u8',
      ),
    );
    expect(mapped.url, startsWith('http://127.0.0.1:'));
    expect(mapped.url, contains('/h/'));
    final response = await http.get(Uri.parse(mapped.url));
    expect(response.statusCode, 200);
    expect(response.body, contains('#EXTM3U'));
    // 查询串原样透传给蜘蛛 localProxy，分片相对行改写回本会话。
    expect(client.lastProxyUri?.queryParameters['do'], 'py');
    expect(client.lastProxyUri?.queryParameters['siteKey'], 'imported1');
    expect(
      client.lastProxyUri?.queryParameters['u'],
      'https://cdn.example.com/v.m3u8',
    );
    expect(response.body, contains('/h/'));
    expect(response.body, contains('seg0.ts'));
  });

  test('proxy:// 无 siteKey 也接（本站上下文转接）', () async {
    final client = _FakePyClient();
    final mapped = await mapSitePlaySource(
      client,
      const DramaPlaySource(url: 'proxy://do=py&type=m3u8&id=START-645'),
    );
    expect(mapped.url, startsWith('http://127.0.0.1:'));
    final response = await http.get(Uri.parse(mapped.url));
    expect(response.statusCode, 200);
    expect(client.lastProxyUri?.queryParameters['id'], 'START-645');
  });

  test('协议相对与裸域名地址补 https', () async {
    final client = _FakePyClient();
    final a = await mapSitePlaySource(
      client,
      const DramaPlaySource(url: '//cdn.example.com/v.m3u8'),
    );
    expect(a.url, 'https://cdn.example.com/v.m3u8');
    final b = await mapSitePlaySource(
      client,
      const DramaPlaySource(url: 'cdn.example.com/v.m3u8'),
    );
    expect(b.url, 'https://cdn.example.com/v.m3u8');
  });

  test('地址尾巴 @Referer= 剥进头表并经代理真带上', () async {
    String? seenReferer;
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => origin.close(force: true));
    origin.listen((request) async {
      seenReferer = request.headers.value('referer');
      request.response.headers.contentType = ContentType(
        'application',
        'vnd.apple.mpegurl',
      );
      request.response.write('#EXTM3U\n#EXTINF:10,\nseg0.ts\n');
      await request.response.close();
    });
    final client = _FakePyClient();
    final mapped = await mapSitePlaySource(
      client,
      DramaPlaySource(
        url:
            'http://127.0.0.1:${origin.port}/v.m3u8@Referer=https://site.example/',
      ),
    );
    expect(mapped.url, startsWith('http://127.0.0.1:'));
    expect(mapped.url, isNot(contains('@Referer=')));
    final response = await http.get(Uri.parse(mapped.url));
    expect(response.statusCode, 200);
    expect(seenReferer, 'https://site.example/');
  });

  test('splitPlayUrlHeaders: ;{头@值} 与 ;{JSON} 与协议相对', () {
    final a = splitPlayUrlHeaders(
      'https://cdn.example.com/v.m3u8;{Referer@https://site.example/&&User-Agent@UA1}',
    );
    expect(a.url, 'https://cdn.example.com/v.m3u8');
    expect(a.headers['Referer'], 'https://site.example/');
    expect(a.headers['User-Agent'], 'UA1');

    final b = splitPlayUrlHeaders(
      'https://cdn.example.com/v.m3u8;{"Referer":"https://site.example/"}',
    );
    expect(b.url, 'https://cdn.example.com/v.m3u8');
    expect(b.headers['Referer'], 'https://site.example/');

    final c = splitPlayUrlHeaders('//cdn.example.com/v.m3u8');
    expect(c.url, 'https://cdn.example.com/v.m3u8');
    expect(c.headers, isEmpty);
  });

  test('proxySchemeQuery 三形态', () {
    expect(
      proxySchemeQuery('proxy://do=py&siteKey=x&u=1'),
      'do=py&siteKey=x&u=1',
    );
    expect(
      proxySchemeQuery('proxy://do=py&siteKey=x?u=1'),
      'do=py&siteKey=x&u=1',
    );
    expect(
      proxySchemeQuery('proxy://127.0.0.1:9978/proxy?do=py&u=1'),
      'do=py&u=1',
    );
    expect(proxySchemeQuery('https://cdn.example.com/v.m3u8'), isNull);
  });

  test('parseTvboxPlay: url 键兜底/JSON 数组串/名\$址/头字符串列表', () {
    expect(
      parseTvboxPlay({
        'parse': 0,
        'playUrl': 'https://cdn.example.com/a.m3u8',
      }).url,
      'https://cdn.example.com/a.m3u8',
    );
    final paired = parseTvboxPlay({
      'parse': 0,
      'url':
          '["720P","https://cdn.example.com/720.m3u8","1080P","https://cdn.example.com/1080.m3u8"]',
    });
    expect(paired.url, 'https://cdn.example.com/720.m3u8');
    expect(paired.variants.single.name, '1080P');

    expect(
      parseTvboxPlay({
        'parse': 0,
        'url':
            '720P-正片\$https://cdn.example.com/720.m3u8#1080P-正片\$https://cdn.example.com/1080.m3u8',
      }).url,
      'https://cdn.example.com/720.m3u8',
    );

    final headed = parseTvboxPlay({
      'parse': 0,
      'url': 'https://cdn.example.com/a.m3u8',
      'header': ['Referer: https://site.example/', 'User-Agent: UA1'],
    });
    expect(headed.headers['Referer'], 'https://site.example/');
    expect(headed.headers['User-Agent'], 'UA1');
  });

  test('parseTvboxPlay: parse=1 但地址已是直链/本地代理放行，播放页仍抛', () {
    expect(
      parseTvboxPlay({'parse': 1, 'url': 'proxy://do=py&siteKey=x&u=1'}).url,
      'proxy://do=py&siteKey=x&u=1',
    );
    expect(
      parseTvboxPlay({
        'parse': '1',
        'url': 'https://cdn.example.com/a.m3u8?token=<redacted>',
      }).url,
      contains('.m3u8'),
    );
    expect(
      () => parseTvboxPlay({
        'parse': 1,
        'url': 'https://site.example/play/123.html',
      }),
      throwsStateError,
    );
  });
}
