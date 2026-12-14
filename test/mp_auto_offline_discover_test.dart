import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_javdb_image.dart';
import 'package:fqapp/actress/javdb_api.dart';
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
        discoverLoader: (_) async => const [
        JavdbMovie(id: '1', number: 'SONE-351', title: '新作甲',
            releaseDate: '2026-12-14', hasCnsub: true,
            coverUrl: 'https://tp.spfcas.com/covers/sone351.jpg'),
        JavdbMovie(id: '2', number: 'ABC-123', title: '新作乙',
            magnetsCount: 3),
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
    expect(find.textContaining('暂无磁力'), findsOneWidget);
    expect(find.textContaining('磁力3条'), findsOneWidget);
    // 点视频卡片本身即订阅番号。
    await tester.tap(find.byKey(const ValueKey('mp-discover-ABC-123')));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 100));
    expect(MpAutoOfflineStore.instance.subs
        .any((s) => s.code == 'ABC-123' && s.enabled && s.movieId == '2'),
        isTrue);
  });

  testWidgets('发现列表翻页加载更多到底明示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MpAutoOfflinePage(discoverLoader: (page) async => switch (page) {
        1 => const [JavdbMovie(id: '1', number: 'AAA-001', title: '第一页')],
        2 => const [JavdbMovie(id: '2', number: 'BBB-002', title: '第二页')],
        _ => const <JavdbMovie>[],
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
