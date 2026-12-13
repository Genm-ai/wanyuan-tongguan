// 12.119 网盘多媒体刮削女优作品批（2026-12-14 用户报障）：
// 1) 女优作品没有数据——关联层把她网盘里的番号作品挂到
//    头像卡名下（meta 女优/父文件夹名/文件名三路，存量
//    记录本地补关联，不重刮）；
// 2) 点头像进视频网格卡片列表，点卡才进播放详情；
// 3) 关联作品生成 strm 条目（actresses 富集规范名、带番
//    号、cloud:// 链接可解析回网盘文件，播放 302 跳直链）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/cloud_drive/pan_actress_works.dart';
import 'package:fqapp/cloud_drive/pan_media_wall.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_strm_virtual_library.dart';

PanScrapeCacheRecord rec({
  required int at,
  required String idk,
  PanScrapedMeta? meta,
  String fileName = '',
  String folderPath = '',
}) => PanScrapeCacheRecord(
  atMs: at,
  identityKey: idk,
  meta: meta,
  fileName: fileName,
  folderPath: folderPath,
);

/// 存量形态：女优文件夹刮成头像卡；名下三部番号——一部
/// meta 没女优靠父夹名、一部 meta 写片假名变体、一部未
/// 识别（负记录）靠父夹名；另有别人作品与广告 txt 不挂。
PanMediaWallData wallFixture() => buildPanMediaWall(
  records: {
    'pan115|folder:act1': rec(
      at: 100,
      idk: 'actress:麻美ゆま',
      meta: const PanScrapedMeta(
        title: '麻美ゆま',
        poster: 'https://img.example/avatar.jpg',
        actresses: ['麻美ゆま'],
        actressAvatars: {'麻美ゆま': 'https://img.example/avatar.jpg'},
        sourceSite: 'actress-db',
      ),
      fileName: '麻美ゆま',
    ),
    'pan115|pan115:file1': rec(
      at: 300,
      idk: 'code:SSIS-001',
      meta: const PanScrapedMeta(
        title: 'SSIS-001 作品一',
        cover: 'https://img.example/1.jpg',
        code: 'SSIS-001',
        sourceSite: 'file',
      ),
      fileName: 'SSIS-001.mp4',
      folderPath: '麻美ゆま',
    ),
    'pan115|pan115:file2': rec(
      at: 200,
      idk: 'code:SSIS-002',
      meta: const PanScrapedMeta(
        title: 'SSIS-002 作品二',
        cover: 'https://img.example/2.jpg',
        code: 'SSIS-002',
        actresses: ['麻美ユマ'],
      ),
      fileName: 'SSIS-002.mp4',
      folderPath: '有码',
    ),
    'pan115|pan115:file3': rec(
      at: 400,
      idk: 'code:ABC-003',
      fileName: 'ABC-003.mp4',
      folderPath: '麻美ゆま',
    ),
    'pan115|pan115:file4': rec(
      at: 500,
      idk: 'code:XYZ-009',
      meta: const PanScrapedMeta(
        title: 'XYZ-009 别人的',
        cover: 'https://img.example/9.jpg',
        code: 'XYZ-009',
        actresses: ['桜空もも'],
      ),
      fileName: 'XYZ-009.mp4',
      folderPath: '桜空もも',
    ),
    'pan115|pan115:ad1': rec(
      at: 600,
      idk: 'film:ad||',
      fileName: '麻美ゆま 广告.txt',
      folderPath: '麻美ゆま',
    ),
  },
  providerScope: {'pan115'},
);

PanMediaWallEntry personOf(PanMediaWallData wall) => [
  for (final g in wall.groups) ...g.entries,
].firstWhere(panIsActressPersonEntry);

void main() {
  group('女优作品关联（存量本地补，不重刮）', () {
    test('头像卡认本人、作品卡不认', () {
      final wall = wallFixture();
      final person = personOf(wall);
      expect(panActressPersonName(person), '麻美ゆま');
      final works = panActressWorksFor(wall, person);
      expect(works.every((e) => !panIsActressPersonEntry(e)), isTrue);
    });

    test('三路关联齐：父夹名/meta变体/未识别番号，别人的与广告不挂', () {
      final wall = wallFixture();
      final works = panActressWorksFor(wall, personOf(wall));
      expect(works.map(panWorkCodeOf).toSet(), {
        'SSIS-001',
        'SSIS-002',
        'ABC-003',
      });
    });

    test('作品数索引给头像卡副题', () {
      final wall = wallFixture();
      final index = panActressWorksIndex(wall);
      expect(index[personOf(wall).itemKey]!.length, 3);
    });
  });

  group('strm 生成（关联网盘番号）', () {
    test('关联作品全进 strm：规范名富集、带番号、未识别也进', () {
      final entries = buildPanStrmVirtualEntries(wallFixture());
      final hers = entries.where((e) => e.actresses.contains('麻美ゆま')).toList();
      expect(hers.map((e) => e.code).toSet(), {
        'SSIS-001',
        'SSIS-002',
        'ABC-003',
      });
      // 本人文件夹卡不进 strm，别人作品不串名。
      expect(entries.any((e) => e.itemKey.contains('folder:')), isFalse);
      final other = entries.firstWhere((e) => e.code == 'XYZ-009');
      expect(other.actresses, ['桜空もも']);
      // 女优维度分组挂得上。
      final grouped = groupPanStrmVirtualEntries(entries, dimension: 'actress');
      expect(grouped['麻美ゆま']!.length, 3);
    });

    test('strm 链接 cloud://网盘/文件id 可解析回（302 跳直链的指针）', () {
      final entries = buildPanStrmVirtualEntries(wallFixture());
      final one = entries.firstWhere((e) => e.code == 'SSIS-001');
      expect(one.strmUri, 'cloud://pan115/file1');
      expect(panParseStrmUri(one.strmUri), ('pan115', 'file1'));
      expect(panParseStrmUri('https://example.com/x.mp4'), isNull);
      expect(panParseStrmUri('cloud://pan115'), isNull);
    });

    test('指纹含 actresses：关联补上指纹变，存量库重同步', () {
      const base = PanStrmVirtualEntry(
        itemKey: 'pan115|pan115:file1',
        providerId: 'pan115',
        itemId: 'pan115:file1',
        fileName: 'SSIS-001.mp4',
        title: 'SSIS-001 作品一',
        cover: '',
        categoryId: 'coded',
        actresses: [],
        maker: '',
        code: 'SSIS-001',
      );
      const enriched = PanStrmVirtualEntry(
        itemKey: 'pan115|pan115:file1',
        providerId: 'pan115',
        itemId: 'pan115:file1',
        fileName: 'SSIS-001.mp4',
        title: 'SSIS-001 作品一',
        cover: '',
        categoryId: 'coded',
        actresses: ['麻美ゆま'],
        maker: '',
        code: 'SSIS-001',
      );
      expect(
        PanStrmVirtualLibrary.entriesFingerprint([base]),
        isNot(PanStrmVirtualLibrary.entriesFingerprint([enriched])),
      );
    });
  });

  group('头像→作品网格→点卡详情', () {
    testWidgets('网格列作品卡，点卡回调作品条目（进详情），不直达', (tester) async {
      final wall = wallFixture();
      final person = personOf(wall);
      final works = panActressWorksFor(wall, person);
      PanMediaWallEntry? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: PanActressWorksPage(
            person: person,
            works: works,
            onTapWork: (e) => tapped = e,
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('pan-actress-works-grid')),
        findsOneWidget,
      );
      expect(find.text('网盘作品 3 部'), findsOneWidget);
      for (final work in works) {
        expect(
          find.byKey(ValueKey('pan-actress-work-card-${work.itemKey}')),
          findsOneWidget,
        );
      }
      await tester.tap(
        find.byKey(ValueKey('pan-actress-work-card-${works.first.itemKey}')),
      );
      await tester.pump();
      expect(tapped?.itemKey, works.first.itemKey);
    });

    testWidgets('没关联作品时空态明示，不编数据', (tester) async {
      final wall = wallFixture();
      await tester.pumpWidget(
        MaterialApp(
          home: PanActressWorksPage(
            person: personOf(wall),
            works: const [],
            onTapWork: (_) {},
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('pan-actress-works-empty')),
        findsOneWidget,
      );
      expect(find.textContaining('还没关联到'), findsOneWidget);
    });

    testWidgets('墙上头像卡副题显作品数', (tester) async {
      final wall = wallFixture();
      final person = personOf(wall);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PanMediaWallView(
              data: wall,
              onTapEntry: (_) {},
              onLongPressEntry: (_) {},
              actressWorkCounts: {person.itemKey: 3},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('3 部作品'), findsWidgets);
    });
  });
}
