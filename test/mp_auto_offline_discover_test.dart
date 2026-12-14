import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/javdb_api.dart';
import 'package:fqapp/cloud_drive/mp_auto_offline.dart';
import 'package:fqapp/cloud_drive/mp_auto_offline_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('右边发现列表显网站视频可订阅', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await MpAutoOfflineStore.instance.ensureLoaded();
    await tester.pumpWidget(MaterialApp(
      home: MpAutoOfflinePage(discoverLoader: () async => const [
        JavdbMovie(id: '1', number: 'SONE-351', title: '新作甲',
            releaseDate: '2026-12-14', hasCnsub: true),
        JavdbMovie(id: '2', number: 'ABC-123', title: '新作乙'),
      ]),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mp-cat-发现')), findsOneWidget);
    expect(find.text('新作甲'), findsOneWidget);
    expect(find.textContaining('SONE-351'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mp-subscribe-SONE-351')));
    await tester.pumpAndSettle();
    expect(find.text('已订阅'), findsOneWidget);
    expect(MpAutoOfflineStore.instance.subs
        .any((s) => s.code == 'SONE-351' && s.enabled), isTrue);
  });

  testWidgets('发现列表加载失败明示重试', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
      home: MpAutoOfflinePage(
          discoverLoader: () async => throw Exception('net')),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mp-discover-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('mp-discover-retry')), findsOneWidget);
  });
}
