import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/system_tts_settings_page.dart';
import 'package:fqapp/services/app_theme.dart';
import 'package:fqapp/widgets/home/home_feed_states.dart';
import 'package:fqapp/widgets/settings/settings_widgets.dart';

/// 系统朗读设置页的空态 / 错态不再是一行裸 Text，而是统一的 [HomeStateView]。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fqapp/system_tts');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    einkModeNotifier.value = false;
    themeModeNotifier.value = ThemeMode.light;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    einkModeNotifier.value = false;
    themeModeNotifier.value = ThemeMode.system;
  });

  Future<void> pumpPage(
    WidgetTester tester,
    Future<Object?> Function(MethodCall call) handler,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(Brightness.light),
        home: const SystemTtsSettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('没有系统引擎时仍可选自带在线朗读', (tester) async {
    await pumpPage(tester, (call) async {
      if (call.method == 'engines') {
        return {'engines': <Object?>[], 'defaultEngine': null};
      }
      return null;
    });

    expect(find.byType(SettingsScaffold), findsOneWidget);
    expect(find.text('没有找到朗读引擎'), findsNothing);
    expect(find.textContaining('自带在线朗读'), findsWidgets);
  });

  testWidgets('读取系统引擎失败时退回自带在线朗读不报错', (tester) async {
    var attempts = 0;
    await pumpPage(tester, (call) async {
      if (call.method == 'engines') {
        attempts++;
        if (attempts == 1) {
          throw PlatformException(
            code: 'engine_unavailable',
            message: '引擎读取失败',
          );
        }
        return {'engines': <Object?>[], 'defaultEngine': null};
      }
      return null;
    });

    expect(find.text('无法读取朗读引擎'), findsNothing);
    expect(find.text('没有找到朗读引擎'), findsNothing);
    expect(find.textContaining('自带在线朗读'), findsWidgets);
    expect(attempts, 1);
  });
}
