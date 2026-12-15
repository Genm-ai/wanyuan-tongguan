import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/engine_site_content.dart';
import 'package:fqapp/services/web_sniff.dart';

void main() {
  group('web_sniff 静态提取', () {
    test('m3u8 优先、转义还原、相对补全、分片图片不命中', () {
      const html = r'''
        <img src="https://cdn.example.com/cover.jpg">
        <script>var a="https:\/\/cdn.example.com\/v\/a.mp4?tok=1";
        var b='/hls/main.m3u8'; var seg="https://cdn.example.com/hls/001.ts";</script>
      ''';
      final urls = extractSniffMediaUrls(
        html,
        'https://site.example.com/play/1',
      );
      expect(urls.first, 'https://site.example.com/hls/main.m3u8');
      expect(urls, contains('https://cdn.example.com/v/a.mp4?tok=1'));
      expect(urls.any((u) => u.endsWith('.ts')), isFalse);
      expect(urls.any((u) => u.endsWith('.jpg')), isFalse);
    });

    test('私网主机判定与候选丢弃', () {
      expect(isNonPublicSniffHost('127.0.0.1'), isTrue);
      expect(isNonPublicSniffHost('192.168.1.1'), isTrue);
      expect(isNonPublicSniffHost('10.0.0.5'), isTrue);
      expect(isNonPublicSniffHost('172.16.0.1'), isTrue);
      expect(isNonPublicSniffHost('100.64.0.1'), isTrue);
      expect(isNonPublicSniffHost('cdn.example.com'), isFalse);
      expect(isNonPublicSniffHost('8.8.8.8'), isFalse);
      final urls = extractSniffMediaUrls(
        'http://192.168.1.9/x.m3u8 https://cdn.example.com/y.m3u8',
        'https://site.example.com/',
      );
      expect(urls, ['https://cdn.example.com/y.m3u8']);
    });

    test('iframe 递归、跨 host 剥敏感头', () async {
      final seenHeaders = <String, Map<String, String>>{};
      final found = await sniffPlayPageMedia(
        'https://site.example.com/play/1',
        headers: const {'Cookie': 'sid=1', 'User-Agent': 'UA'},
        fetcher: (url, headers) async {
          seenHeaders[url] = headers;
          if (url.contains('site.example.com')) {
            return '<iframe src="https://player.other.com/embed/9"></iframe>';
          }
          return '<video src="https://cdn.example.com/movie.m3u8"></video>';
        },
      );
      expect(found, ['https://cdn.example.com/movie.m3u8']);
      expect(
        seenHeaders['https://player.other.com/embed/9']?['Cookie'],
        isNull,
      );
      expect(
        seenHeaders['https://player.other.com/embed/9']?['User-Agent'],
        'UA',
      );
    });

    test('私网播放页不拉', () async {
      var called = false;
      final found = await sniffPlayPageMedia(
        'http://127.0.0.1:9978/play',
        fetcher: (url, headers) async {
          called = true;
          return '';
        },
      );
      expect(found, isEmpty);
      expect(called, isFalse);
    });
  });

  group('parseTvboxPlayResolved 嗅探兜底', () {
    test('parse=1 非 MacCMS 页嗅探出直链、Referer 补播放页', () async {
      final source = await parseTvboxPlayResolved(
        {'parse': 1, 'url': 'https://site.example.com/watch/1'},
        sniffer: (url, headers) async => [
          'https://cdn.example.com/main.m3u8',
          'https://cdn.example.com/bak.mp4',
        ],
      );
      expect(source.url, 'https://cdn.example.com/main.m3u8');
      expect(source.headers['Referer'], 'https://site.example.com/watch/1');
      expect(source.variants.single.url, 'https://cdn.example.com/bak.mp4');
    });

    test('嗅探全失败回原错误', () async {
      expect(
        () => parseTvboxPlayResolved({
          'parse': 1,
          'url': 'https://site.example.com/watch/1',
        }, sniffer: (url, headers) async => const []),
        throwsStateError,
      );
    });

    test('变体自带 header 不丢、主候选头并入主头表', () {
      final source = parseTvboxPlay({
        'header': {'User-Agent': 'UA'},
        'url': [
          {
            'name': '主线',
            'url': 'https://a.example.com/1.m3u8',
            'header': {'Referer': 'https://a.example.com/'},
          },
          {
            'name': '备线',
            'url': 'https://b.example.com/2.m3u8',
            'header': 'Referer: https://b.example.com/',
          },
        ],
      });
      expect(source.headers['Referer'], 'https://a.example.com/');
      expect(
        source.variants.single.headers['Referer'],
        'https://b.example.com/',
      );
    });
  });
}
