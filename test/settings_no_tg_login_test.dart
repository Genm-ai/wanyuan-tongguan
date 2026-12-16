import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/settings_page.dart';
import 'package:fqapp/services/app_theme.dart';

/// 守卫（2026-11-30 用户令：电报 TG 登入没用、删除；火蚁侧整套拆除电报
/// 子系统，凡人按镜像总规对齐）：凡人从来没有 TG 登入——设置账号分类下
/// 只有「红果账号」一项。本测试钉死这一状态，防止后续同步/搬运把 TG
/// 登入入口、登入页或登入态带回设置面。实查账见工地 REPORT.md
/// （xiuxian_tg_login_remove_20261130）。
/// 2026-12-16 用户令 app 内那个 tg 鉴权删掉不要显示出来：设置账号分类
/// 的「TG 鉴权」入口同摘（鉴权走机器人个人包注入免输入，后台鉴权门
/// 保留），本守卫一并钉死 TG 鉴权不回设置面。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    einkModeNotifier.value = false;
    oledModeNotifier.value = false;
    themeModeNotifier.value = ThemeMode.light;
  });

  tearDown(() {
    einkModeNotifier.value = false;
    oledModeNotifier.value = false;
    themeModeNotifier.value = ThemeMode.system;
  });

  Future<void> pumpSettings(WidgetTester tester) async {
    // 设置首页是双列网格分类卡：给足高度让全部分类一次可见，
    // 不靠滚动找「账号」（旧 ListView 拖法在网格版恒找不到）。
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(Brightness.light),
        home: const SettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool isTgLoginText(String text) {
    final lower = text.toLowerCase();
    return text.contains('电报') ||
        lower.contains('telegram') ||
        lower.contains('tg 登录') ||
        lower.contains('tg登入') ||
        lower.contains('tg 登入') ||
        lower.contains('tg 鉴权') ||
        lower.contains('tg鉴权') ||
        lower.contains('绑定 tg');
  }

  List<String> visibleTexts(WidgetTester tester) {
    return tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .toList();
  }

  testWidgets('设置首页全部分类无电报/TG 登入与 TG 鉴权字样', (tester) async {
    await pumpSettings(tester);

    final seen = visibleTexts(tester).toSet();

    expect(seen.any((t) => t == '账号'), isTrue, reason: '账号分类应在设置首页');
    final offenders = seen.where(isTgLoginText).toList();
    expect(offenders, isEmpty, reason: '设置首页出现电报/TG 登入字样: $offenders');
  });

  testWidgets('账号分类无电报/TG 登入与 TG 鉴权入口', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.text('账号'));
    await tester.pumpAndSettle();

    expect(find.text('红果账号'), findsOneWidget);
    expect(find.text('TG 鉴权'), findsNothing);
    final texts = visibleTexts(tester);
    final offenders = texts.where(isTgLoginText).toList();
    expect(offenders, isEmpty, reason: '账号分类出现电报/TG 登入字样: $offenders');
  });
}
