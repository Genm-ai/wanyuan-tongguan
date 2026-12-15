import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_javdb_image.dart';
import 'package:fqapp/cloud_drive/mp_discover_sources.dart';
import 'package:fqapp/cloud_drive/mp_auto_offline.dart';
import 'package:fqapp/cloud_drive/mp_auto_offline_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('右边发现列表显网站视频可订阅', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await MpAutoOfflineStore.instance.ensureLoaded();
    await tester.pumpWidget(MaterialApp(
      home: MpAutoOfflinePage(
        runner: () async => const MpRunResult(message: '已查新'),
        magnetLoader: (_) async => const [
          (source: 'JavPK', name: 'ABC-123.mp4',
           url: 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
           sizeLabel: '2.1GiB'),
        ],
        discoverLoader: (_) async => const [
        MpDiscoverItem(movieId: '1', code: 'SONE-351', title: '新作甲',
            releaseDate: '2026-12-14', hasCnsub: true,
            cover: 'https://tp.spfcas.com/covers/sone351.jpg',
            sourceLabels: ['JavDB']),
        MpDiscoverItem(movieId: '2', code: 'ABC-123', title: '新作乙',
            magnetsCount: 3, sourceLabels: ['JavDB', 'JavPK']),
      ]),
    ));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('mp-cat-发现')), findsOneWidget);
    expect(find.text('新作甲'), findsOneWidget);
    // 2 列卡片带封面：JavDB 图 XOR 加密走解密图组件，
    // 普通 Image.network 解不出只剩图标（127 实报）。
    expect(find.byType(GridView), findsOneWidget);
    expect(find.byType(ActressNetImage), findsOneWidget);
    expect(find.textContaining('SONE-351'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mp-subscribe-SONE-351')));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('已订阅'), findsOneWidget);
    expect(MpAutoOfflineStore.instance.subs
        .any((s) => s.code == 'SONE-351' && s.enabled), isTrue);
    // 卡片带磁力站作品 id 落账，供直取磁力；无磁力明示等磁力。
    expect(MpAutoOfflineStore.instance.subs
        .firstWhere((s) => s.code == 'SONE-351').movieId, '1');
    expect(find.textContaining('磁力3条'), findsOneWidget);
    // 多站混合来源标注上卡。
    expect(find.textContaining('来源：JavDB · JavPK'), findsOneWidget);
    // 点视频卡片进详情页获取磁力，订阅并自动离线。
    await tester.tap(find.byKey(const ValueKey('mp-discover-ABC-123')));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('mp-detail-list')), findsOneWidget);
    expect(find.textContaining('JavPK'), findsWidgets);
    expect(find.textContaining('2.1GiB'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mp-detail-subscribe')));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(MpAutoOfflineStore.instance.subs
        .any((s) => s.code == 'ABC-123' && s.enabled && s.movieId == '2'),
        isTrue);
    // 详情取到的磁力直接落等待任务供自动离线提交。
    expect(MpAutoOfflineStore.instance.tasks
        .any((t) => t.code == 'ABC-123' && t.link.startsWith('magnet:')),
        isTrue);
    expect(find.byKey(const ValueKey('mp-detail-note')), findsOneWidget);
  });

  testWidgets('发现列表翻页加载更多到底明示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MpAutoOfflinePage(discoverLoader: (page) async => switch (page) {
        1 => const [MpDiscoverItem(code: 'AAA-001', title: '第一页')],
        2 => const [MpDiscoverItem(code: 'BBB-002', title: '第二页')],
        _ => const <MpDiscoverItem>[],
      }),
    ));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('第一页'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('mp-discover-more')));
    await tester.tap(find.byKey(const ValueKey('mp-discover-more')));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('第二页'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('mp-discover-more')));
    await tester.tap(find.byKey(const ValueKey('mp-discover-more')));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('到底了'), findsOneWidget);
    expect(find.byKey(const ValueKey('mp-discover-more')), findsNothing);
  });

  testWidgets('发现列表加载失败明示重试', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
      home: MpAutoOfflinePage(
          discoverLoader: (_) async => throw Exception('net')),
    ));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('mp-discover-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('mp-discover-retry')), findsOneWidget);
  });
}
