// 网盘账号管理页能下滑（2026-12-14 测试版反馈一）：
// CloudTabPage 的 Expanded 里误用 embedded 禁滚动模式，
// 整页滑不动、下面网盘看不到。默认主体必须自滚。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/cloud_drive/cloud_drive_screen.dart';
import 'package:fqapp/cloud_drive/cloud_drive_settings.dart';
import 'package:fqapp/cloud_drive/cloud_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('账号管理列表可下滑到底部广告过滤', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await tester.runAsync(() => CloudDriveSettings.load());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudDriveBody(
            settings: settings,
            providers: createCloudDriveProviders(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final list = tester.widget<ListView>(find.byType(ListView).first);
    expect(list.physics, isNot(isA<NeverScrollableScrollPhysics>()));
    expect(list.shrinkWrap, isFalse);
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('广告视频过滤'), findsOneWidget);
  });
}
