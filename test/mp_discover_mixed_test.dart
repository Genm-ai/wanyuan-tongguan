import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/javdb_api.dart';
import 'package:fqapp/cloud_drive/mp_discover_sources.dart';

void main() {
  test('JavPK列表解析图片链标题链合并认番号', () {
    final items = javpkDiscoverOf('''
      <a href="/article/abc.html"><img src="https://img.example/a.jpg"></a>
      <a href="/article/abc.html">[SONE-351] 新作甲</a>
      <a href="/article/def.html">[ABC-123] 新作乙</a>
      <a href="/article/ghi.html">没有番号的帖子</a>
    ''');
    expect(items.map((e) => e.code), ['SONE-351', 'ABC-123']);
    expect(items.first.title, '新作甲');
    expect(items.first.cover, 'https://img.example/a.jpg');
    expect(items.first.sourceLabels, ['JavPK']);
  });

  test('1wk列表解析atob块帖子卡认番号封面标题', () {
    final block = base64Encode(
      utf8.encode('''
      <div class="post grid">
        <a href="/c/xyz.html"><img src="https://img.example/b.jpg"></a>
        <span class="time">2026-12-15 SONE-351</span>
        <a href="/c/xyz.html">新作甲的完整标题</a>
      </div>
    '''),
    );
    final items = onewkDiscoverOf('<script>atob("$block")</script>');
    expect(items.single.code, 'SONE-351');
    expect(items.single.title, '新作甲的完整标题');
    expect(items.single.cover, 'https://img.example/b.jpg');
    expect(items.single.sourceLabels, ['1wk']);
  });

  test('多站混合交错同番号合并来源互补', () {
    final merged = mpMergeDiscover([
      const [
        MpDiscoverItem(
          code: 'SONE-351',
          title: '甲',
          movieId: '1',
          magnetsCount: 3,
          sourceLabels: ['JavDB'],
        ),
        MpDiscoverItem(code: 'AAA-001', title: '丙', sourceLabels: ['JavDB']),
      ],
      const [
        MpDiscoverItem(
          code: 'sone351',
          title: '甲乙',
          cover: 'https://img.example/a.jpg',
          sourceLabels: ['JavPK'],
        ),
        MpDiscoverItem(code: 'BBB-002', title: '丁', sourceLabels: ['JavPK']),
      ],
    ]);
    expect(merged.map((e) => e.code), ['SONE-351', 'AAA-001', 'BBB-002']);
    expect(merged.first.sourceLabels, ['JavDB', 'JavPK']);
    expect(merged.first.movieId, '1');
    expect(merged.first.magnetsCount, 3);
    expect(merged.first.cover, 'https://img.example/a.jpg');
  });

  test('混合取页单站挂其余照常全挂才抛', () async {
    final mixed = MpMixedDiscover(
      javdbLatest: (_) async => const [
        JavdbMovie(id: '1', number: 'SONE-351', title: '甲'),
      ],
      fetch: (url) async {
        if (url.contains('javpk')) throw Exception('down');
        return '''
          <div class="post grid">
            <a href="/c/x.html">乙的标题</a>
            <span class="time">ABC-123</span>
          </div>''';
      },
    );
    final items = await mixed.loadPage(1);
    expect(items.map((e) => e.code), containsAll(['SONE-351', 'ABC-123']));

    final allDown = MpMixedDiscover(
      javdbLatest: (_) async => throw Exception('down'),
      fetch: (_) async => throw Exception('down'),
    );
    expect(allDown.loadPage(1), throwsStateError);
  });
}
