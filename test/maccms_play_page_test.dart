import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/maccms_play_page.dart';

String b64(String s) => base64Encode(utf8.encode(s));

/// JS escape() 形态：非 ASCII 转 %uXXXX，保留字符原样。
String jsEscape(String s) {
  final out = StringBuffer();
  for (final unit in s.codeUnits) {
    if (unit < 128 &&
        RegExp(r'[A-Za-z0-9@*_+\-./]').hasMatch(String.fromCharCode(unit))) {
      out.writeCharCode(unit);
    } else if (unit < 256) {
      out.write('%${unit.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    } else {
      out.write('%u${unit.toRadixString(16).toUpperCase().padLeft(4, '0')}');
    }
  }
  return out.toString();
}

void main() {
  group('isMacCmsPlayUrl', () {
    test('只认苹果CMS播放页', () {
      expect(
        isMacCmsPlayUrl(
          'https://a.com/index.php/vod/play/id/123/sid/1/nid/2.html',
        ),
        isTrue,
      );
      expect(
        isMacCmsPlayUrl(
          'https://a.com/index.php/vod/play/id/123/sid/1/nid/2.html?x=1',
        ),
        isTrue,
      );
      expect(
        isMacCmsPlayUrl('https://a.com/index.php/vod/detail/id/1.html'),
        isFalse,
      );
      expect(
        isMacCmsPlayUrl('https://a.com/vod/play/id/1/sid/1/nid/1.html'),
        isFalse,
      );
      expect(isMacCmsPlayUrl('https://a.com/x/index.m3u8'), isFalse);
    });
  });

  group('extractPlayerAaaa', () {
    test('括号配平，字符串里的 {} 不带偏', () {
      const html =
          '<script>var player_aaaa={"flag":"play","encrypt":0,'
          '"url":"https://cdn/a{b}.m3u8","note":"}x{"};</script>';
      final config = extractPlayerAaaa(html);
      expect(config, contains('"url"'));
      expect(parsePlayerAaaaUrl(config), 'https://cdn/a{b}.m3u8');
    });

    test('无配置回空', () {
      expect(extractPlayerAaaa('<html>VIP</html>'), '');
      expect(parsePlayerAaaaUrl(''), '');
    });
  });

  group('三种加密', () {
    test('encrypt=0 明文', () {
      expect(
        decodeMacCmsUrl('https://cdn/x/index.m3u8', 0),
        'https://cdn/x/index.m3u8',
      );
    });

    test('encrypt=1 base64+unescape', () {
      const plain = 'https://cdn/中文目录/index.m3u8';
      expect(decodeMacCmsUrl(b64(jsEscape(plain)), 1), plain);
    });

    test('encrypt=2 base64 UTF-8 明文自动判断', () {
      const plain = 'https://cdn/中文目录/index.m3u8';
      expect(decodeMacCmsUrl(b64(plain), 2), plain);
    });

    test('encrypt=2 base64 转义串自动判断', () {
      const plain = 'https://cdn/中文目录/index.m3u8';
      expect(decodeMacCmsUrl(b64(jsEscape(plain)), 2), plain);
    });

    test('encrypt=2 base64+JSON 取内层 url', () {
      final payload = b64(jsonEncode({'url': 'https://cdn/y/index.m3u8'}));
      expect(decodeMacCmsUrl(payload, 2), 'https://cdn/y/index.m3u8');
    });

    test('整页配置解析', () {
      final html =
          'var player_aaaa=${jsonEncode({'encrypt': 1, 'url': b64(jsEscape('https://cdn/z/index.m3u8'))})};';
      expect(
        parsePlayerAaaaUrl(extractPlayerAaaa(html)),
        'https://cdn/z/index.m3u8',
      );
    });
  });

  group('封面反推探测', () {
    test('候选目录+常见命名', () {
      final candidates = macCmsProbeCandidates(
        'https://cdn.com/vod/2024/abc/cover.jpg',
      );
      expect(candidates.first, 'https://cdn.com/vod/2024/abc/index.m3u8');
      expect(
        candidates,
        contains('https://cdn.com/vod/2024/abc/hls/index.m3u8'),
      );
      expect(
        candidates,
        contains('https://cdn.com/vod/2024/abc/1000kb/hls/index.m3u8'),
      );
      expect(candidates, contains('https://cdn.com/vod/2024/abc/0.m3u8'));
      expect(candidates, contains('https://cdn.com/vod/2024/index.mp4'));
      expect(macCmsProbeCandidates('not-a-url'), isEmpty);
    });

    test('探测判定', () {
      expect(
        isPlayableProbeResponse(
          statusCode: 200,
          contentType: 'text/html',
          bodyStart: '#EXTM3U\n',
        ),
        isTrue,
      );
      expect(
        isPlayableProbeResponse(
          statusCode: 206,
          contentType: 'video/mp4',
          bodyStart: '',
        ),
        isTrue,
      );
      expect(
        isPlayableProbeResponse(
          statusCode: 404,
          contentType: 'video/mp4',
          bodyStart: '#EXTM3U',
        ),
        isFalse,
      );
      expect(
        isPlayableProbeResponse(
          statusCode: 200,
          contentType: 'text/html',
          bodyStart: '<html>',
        ),
        isFalse,
      );
    });

    test('VIP页无配置走封面探测', () async {
      final url = await resolveMacCmsPlayPage(
        'https://a.com/index.php/vod/play/id/1/sid/1/nid/1.html',
        pageFetcher: (_, [headers = const {}]) async =>
            '<meta property="og:image" content="https://cdn.com/v/abc/cover.jpg">VIP',
        prober: (candidate, [headers = const {}]) async =>
            candidate.endsWith('/hls/index.m3u8') && candidate.contains('/abc/')
            ? const MacCmsProbeResponse(statusCode: 200, bodyStart: '#EXTM3U')
            : const MacCmsProbeResponse(statusCode: 404),
      );
      expect(url, 'https://cdn.com/v/abc/hls/index.m3u8');
    });

    test('非播放页不动', () async {
      var fetched = false;
      final url = await resolveMacCmsPlayPage(
        'https://a.com/index.php/vod/detail/id/1.html',
        pageFetcher: (_, [headers = const {}]) async {
          fetched = true;
          return '';
        },
      );
      expect(url, '');
      expect(fetched, isFalse);
    });
  });
}
