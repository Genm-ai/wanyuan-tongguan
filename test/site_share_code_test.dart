import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fqapp/hiker/haikuo_clipboard.dart';
import 'package:fqapp/hiker/haikuo_cloud6.dart';
import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/services/site_share_code.dart';
import 'package:fqapp/services/source_registry.dart';

void main() {
  const pySource = '''
# -*- coding: utf-8 -*-
class Spider:
    def homeContent(self, filter):
        return {"class": [{"type_id": "1", "type_name": "全部"}]}
''';

  SiteSharePayload payload() => const SiteSharePayload(
    kind: SourceKind.pyImport,
    name: '🔞测试站',
    source: pySource,
    contentType: ContentType.video,
    fileBaseName: 'testsite',
  );

  test('长口令往返：py 本体/站名/类型不丢，海阔口令不误认', () {
    final code = buildSiteShareLongCode(payload());
    expect(looksLikeSiteShareCode(code), isTrue);
    final back = parseSiteShareLongCode(code);
    expect(back, isNotNull);
    expect(back!.kind, SourceKind.pyImport);
    expect(back.name, '🔞测试站');
    expect(back.source, pySource);
    expect(back.contentType, ContentType.video);
    expect(back.fileBaseName, 'testsite');
    // 海阔 ￥ 口令不是站点分享。
    expect(
      parseSiteShareLongCode('海阔视界规则分享，当前分享的是：小程序￥home_rule￥AAAA￥'),
      isNull,
    );
    expect(parseSiteShareLongCode('随便一段文字'), isNull);
  });

  test('云6短码分享文本：站点段头，剪贴板识别带站名', () {
    final text = buildCloud6ShareText(
      path: 'abc123def456gh78',
      password: 'x9y8z7',
      title: '🔞测试站',
      label: '站点',
    );
    expect(text, '云6oooole/xxxxxx/abc123def456gh78@x9y8z7\n站点：🔞测试站');
    final candidates = HaikuoClipboardScan.extract(text);
    expect(candidates.length, 1);
    expect(candidates.single.label, '🔞测试站');
    expect(candidates.single.text, contains('云6oooole/'));
  });

  test('长口令剪贴板识别：候选标签是站名', () {
    final candidates = HaikuoClipboardScan.extract(
      buildSiteShareLongCode(payload()),
    );
    expect(candidates.length, 1);
    expect(candidates.single.label, '🔞测试站');
  });

  test('云6短码取回：站点载荷解出，海阔载荷回 null 走原链', () async {
    final longCode = buildSiteShareLongCode(payload());
    final client = MockClient((request) async {
      expect(request.url.path, contains('abc123'));
      return http.Response.bytes(
        utf8.encode(jsonEncode({'return_code': 0, 'data': longCode})),
        200,
      );
    });
    final resolved = await resolveSiteSharePayload(
      '云6oooole/xxxxxx/abc123@pw1234',
      client: client,
    );
    expect(resolved?.name, '🔞测试站');
    expect(resolved?.source, pySource);

    final hikerClient = MockClient(
      (_) async => http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'return_code': 0,
            'data': '海阔视界规则分享，当前分享的是：小程序￥home_rule￥AAAA￥',
          }),
        ),
        200,
      ),
    );
    expect(
      await resolveSiteSharePayload(
        '云6oooole/xxxxxx/abc123@pw1234',
        client: hikerClient,
      ),
      isNull,
    );
  });

  test('短码折行复制能导入：换行/空格/全角/o抄成0都认真短码', () {
    // 2026-12-15 用户截图形态：电报气泡折行后复制进剪贴板。
    const wrapped = '云6oooole/xxxxxx\n/abc123def456gh78@x9y8z7\n站点：测试站';
    final candidates = HaikuoClipboardScan.extract(wrapped);
    expect(candidates.length, 1);
    expect(candidates.single.label, '测试站');
    expect(
      HaikuoCodec.cloudApiUrl(candidates.single.text),
      'https://pasteme.tyrantg.com/api/getContent/abc123def456gh78@x9y8z7',
    );
    expect(
      HaikuoCodec.cloudApiUrl('云6oooole／xxxxxx／abc123 @ pw1234'),
      'https://pasteme.tyrantg.com/api/getContent/abc123@pw1234',
    );
    expect(
      HaikuoCodec.cloudApiUrl('云60000le/xxxxxx/abc123@pw1234'),
      'https://pasteme.tyrantg.com/api/getContent/abc123@pw1234',
    );
    // 只复制到固定前缀：明说不完整，不拿 xxxxxx 去取回。
    expect(
      () => HaikuoCodec.cloudApiUrl('云6oooole/xxxxxx\n站点：测试站'),
      throwsA(
        isA<HaikuoFormatException>().having(
          (e) => e.message,
          'message',
          contains('不完整'),
        ),
      ),
    );
  });

  test('云6取回网络层失败重试一次，业务错误不重试', () async {
    final longCode = buildSiteShareLongCode(payload());
    var calls = 0;
    final flaky = MockClient((request) async {
      calls++;
      if (calls == 1) return http.Response('bad gateway', 502);
      return http.Response.bytes(
        utf8.encode(jsonEncode({'return_code': 0, 'data': longCode})),
        200,
      );
    });
    final resolved = await resolveSiteSharePayload(
      '云6oooole/xxxxxx\n/abc123@pw1234',
      client: flaky,
    );
    expect(resolved?.name, '🔞测试站');
    expect(calls, 2);

    var businessCalls = 0;
    final wrongPassword = MockClient((request) async {
      businessCalls++;
      return http.Response.bytes(
        utf8.encode(jsonEncode({'return_code': 4001, 'data': ''})),
        200,
      );
    });
    await expectLater(
      fetchCloudShareText(
        '云6oooole/xxxxxx/abc123@pw1234',
        client: wrongPassword,
      ),
      throwsA(isA<HaikuoFormatException>()),
    );
    expect(businessCalls, 1);
  });

  test('可分享判定：导入/安装 py 可分享，jar/无本体不可', () {
    SourceEntry entry(SourceKind kind, Map<String, dynamic> extra) =>
        SourceEntry(id: 'x', name: '站', kind: kind, extra: extra);
    expect(
      isShareableSiteEntry(
        entry(SourceKind.pyImport, {'path': '/tmp/a.py', 'siteZone': 'plugin'}),
      ),
      isTrue,
    );
    expect(
      isShareableSiteEntry(entry(SourceKind.pyImport, {'path': ''})),
      isFalse,
    );
    expect(
      isShareableSiteEntry(entry(SourceKind.jarImport, {'path': '/tmp/a.jar'})),
      isFalse,
    );
  });
}
