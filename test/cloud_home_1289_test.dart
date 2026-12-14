import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/cloud_drive/pan_media_wall.dart';
import 'package:fqapp/cloud_drive/pan_scrape_auto_queue.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_strm_virtual_library.dart';
import 'package:fqapp/services/film_detail_fill.dart';
import 'package:fqapp/widgets/home/home_scrape_progress_button.dart';
import 'package:fqapp/widgets/series_detail/moyi_detail_theme.dart';

void main() {
  test('12.89 资料补全：中文标题提不到番号时从集文件名提', () {
    final code = resolveFilmCode(
      id: 'cloud:pan115:12345',
      title: '新人、拥有傲人F罩杯的专属模特 风见渚正式出道AV！(BOD)',
      extraTexts: const ['MIDA-817.mp4'],
    );
    expect(code.toUpperCase(), contains('MIDA'));
    expect(code, contains('817'));
  });

  test('12.89 覆盖层序列化往返不丢字段', () {
    const fill = FilmDetailFill(
      code: 'MIDA-817',
      cover: 'https://example.com/c.jpg',
      synopsis: '简介',
      cast: [FilmFillCast(name: '风见渚', avatar: 'https://example.com/a.jpg')],
      stills: ['https://example.com/s.jpg'],
    );
    final back = FilmDetailFill.fromJson(fill.toJson());
    expect(back.code, 'MIDA-817');
    expect(back.cover, fill.cover);
    expect(back.cast.single.name, '风见渚');
    expect(back.stills, fill.stills);
    expect(back.isEmpty, isFalse);
  });

  test('12.89 详情标题样式 10sp', () {
    expect(moyiTitleStyle.fontSize, 10);
  });

  testWidgets('12.89 顶栏刮削钮：静止显入口，刮削中显百分比，点击看进度', (tester) async {
    PanScrapeAutoBootstrap.resetForTest();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: HomeScrapeProgressButton())),
      ),
    );
    expect(find.byIcon(Icons.cloud_download_outlined), findsOneWidget);

    PanScrapeAutoBootstrap.progressListenable.value =
        const PanScrapeProgressSnapshot({
          'pan115': PanScrapeProviderProgress(
            providerId: 'pan115',
            discovering: false,
            discoveryCapped: false,
            discovered: 10,
            scrapeDone: 5,
            scrapeTotal: 10,
            disposing: 0,
            rateLimited: false,
          ),
        });
    await tester.pump();
    expect(find.text('50'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.byKey(const Key('home_brand_scrape_progress')));
    // 圆圈不定值旋转永不静止，pumpAndSettle 必超时，固定泵帧。
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('刮削进度'), findsOneWidget);
    expect(find.textContaining('已刮 5 / 10'), findsOneWidget);
    PanScrapeAutoBootstrap.resetForTest();
  });

  testWidgets('网盘页刮削圆圈：刮削时旋转显示，停了消失', (tester) async {
    PanScrapeAutoBootstrap.resetForTest();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: HomeScrapeProgressButton(onlyWhenActive: true)),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const Key('home_brand_scrape_progress')), findsNothing);

    PanScrapeAutoBootstrap.progressListenable.value =
        const PanScrapeProgressSnapshot({
          'pan115': PanScrapeProviderProgress(
            providerId: 'pan115',
            discovering: false,
            discoveryCapped: false,
            discovered: 10,
            scrapeDone: 5,
            scrapeTotal: 10,
            disposing: 0,
            rateLimited: false,
          ),
        });
    await tester.pump();
    final indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(indicator.value, isNull, reason: '不定值才真旋转');
    expect(find.text('50'), findsOneWidget);

    PanScrapeAutoBootstrap.progressListenable.value =
        const PanScrapeProgressSnapshot({
          'pan115': PanScrapeProviderProgress(
            providerId: 'pan115',
            discovering: false,
            discoveryCapped: false,
            discovered: 10,
            scrapeDone: 10,
            scrapeTotal: 10,
            disposing: 0,
            rateLimited: false,
          ),
        });
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    PanScrapeAutoBootstrap.resetForTest();
  });

  test('12.89 strm 虚拟分类：只收刮到视频，按类别/女优/片商分组', () {
    PanMediaWallEntry e(String k, String cat, {bool folder = false}) =>
        PanMediaWallEntry(
          itemKey: k,
          providerId: 'pan115',
          itemId: k,
          identityKey: k,
          categoryId: cat,
          title: '片$k',
          cover: '',
          backdrop: '',
          rating: '',
          year: '',
          atMs: 1,
          scraped: true,
          isFolder: folder,
          fileName: '$k.mp4',
          meta: const PanScrapedMeta(
            title: '片',
            actresses: ['风见渚'],
            maker: 'MOODYZ',
            code: 'MIDA-817',
          ),
        );
    final wall = PanMediaWallData(
      hero: const [],
      recent: [e('a', 'coded'), e('f', 'coded', folder: true)],
      groups: [
        PanMediaWallGroup(id: 'coded', label: '有码', entries: [e('a', 'coded')]),
      ],
      unidentified: [e('u', 'unidentified')],
      ads: const [],
      scrapedCount: 1,
    );
    final entries = buildPanStrmVirtualEntries(wall);
    expect(entries.length, 1);
    expect(entries.single.strmUri, 'cloud://pan115/a');
    expect(
      groupPanStrmVirtualEntries(entries, dimension: 'category').keys,
      contains('有码'),
    );
    expect(
      groupPanStrmVirtualEntries(entries, dimension: 'actress').keys,
      contains('风见渚'),
    );
    expect(
      groupPanStrmVirtualEntries(entries, dimension: 'maker').keys,
      contains('MOODYZ'),
    );
  });
}
