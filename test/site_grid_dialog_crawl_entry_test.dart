// 「选择站点」弹窗里的爬取入口（2026-12-08 用户令：
// 「切换站点也要支持爬取到数据」）：非内置站编辑态点卡出菜单，
// 第一项是「爬取数据」，点了先关弹窗再把站交给调用方。
// 普通态长按已恢复为直接卸载该站（2026-12-15 用户令）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/widgets/site_grid_dialog.dart';

const _entries = <SiteGridEntry>[
  (
    id: 'b-video-1',
    name: '壹号影视',
    zone: SiteGridZone.builtin,
    group: SiteGridGroup.video,
  ),
  (
    id: 'i-video-1',
    name: '导入影视',
    zone: SiteGridZone.import,
    group: SiteGridGroup.video,
  ),
  (
    id: 'i-video-2',
    name: '导入贰号',
    zone: SiteGridZone.import,
    group: SiteGridGroup.video,
  ),
];

Future<void> _openDialog(
  WidgetTester tester, {
  Future<void> Function(SiteGridEntry entry)? onCrawlSite,
  SiteGridZone initialZone = SiteGridZone.builtin,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (buttonContext) => TextButton(
              onPressed: () => showSiteGridDialog(
                context: buttonContext,
                sites: _entries,
                initialZone: initialZone,
                onCrawlSite: onCrawlSite,
              ),
              child: const Text('打开站点库'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开站点库'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('site-grid-dialog')), findsOneWidget);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('编辑态点导入站出「爬取数据」，点了关弹窗并把站交出去', (tester) async {
    final crawled = <String>[];
    await _openDialog(
      tester,
      onCrawlSite: (entry) async => crawled.add(entry.id),
      initialZone: SiteGridZone.import,
    );

    await tester.tap(find.byKey(const ValueKey('site-grid-edit-toggle')));
    // 编辑态站卡抖动动画常驻，pumpAndSettle 永不落定，定步 pump。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('导入影视'));
    await tester.pump(const Duration(milliseconds: 400));

    final item = find.byKey(const ValueKey('site-grid-site-crawl'));
    expect(item, findsOneWidget);
    expect(find.text('爬取数据'), findsOneWidget);

    await tester.tap(item);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 600));

    expect(crawled, ['i-video-1']);
    // 选择站点弹窗先关掉，爬取窗口在干净的上层开。
    expect(find.byKey(const ValueKey('site-grid-dialog')), findsNothing);
  });

  testWidgets('没给爬取回调时，菜单里没有这一项', (tester) async {
    await _openDialog(tester, initialZone: SiteGridZone.import);

    await tester.tap(find.byKey(const ValueKey('site-grid-edit-toggle')));
    // 编辑态站卡抖动动画常驻，pumpAndSettle 永不落定，定步 pump。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('导入影视'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const ValueKey('site-grid-site-crawl')), findsNothing);
    expect(find.byKey(const ValueKey('site-grid-hiker-menu')), findsOneWidget);
  });

  testWidgets('内置站菜单不出爬取项（内置站是自带源，不涉及爬取）', (tester) async {
    await _openDialog(tester, onCrawlSite: (_) async {});

    await tester.tap(find.byKey(const ValueKey('site-grid-edit-toggle')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('壹号影视'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const ValueKey('site-grid-site-crawl')), findsNothing);
  });
}
