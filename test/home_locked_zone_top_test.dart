import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/home_page.dart';
import 'package:fqapp/pages/home_provider.dart';
import 'package:fqapp/services/api_client.dart';
import 'package:fqapp/widgets/home/home_hero.dart';

/// 测试版反馈十（用户 2026-12-14 18:33 令，18:34 补演员库不用）：
/// 其他区域同点播口径——删顶部黑底白字「返回选择页签」条，
/// 头像品牌行上移贴顶，分类行紧跟品牌行占头像行原来的位置。
void main() {
  HomeNotifier testNotifier() => HomeNotifier(
    usesLocalTabs: true,
    homepageLoader:
        ({int tabType = 2, int offset = 0, String? sessionId}) async =>
            HomepagePage(items: const [], nextOffset: null, sessionId: null),
    searchLoader: (query, {int page = 1}) async => const [],
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final (label, tabId) in [
    ('推荐', 'home'),
    ('小说', 'novel'),
    ('漫画', 'comic'),
    ('听书', 'listen'),
  ]) {
    testWidgets('$label锁区：无黑底返回条，头像行贴顶', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [homeProvider.overrideWith(testNotifier)],
          child: MaterialApp(
            home: HomePage(
              lockedZoneLabel: label,
              tabId: tabId,
              tabPickerIds: const ['home', 'novel', 'comic', 'listen'],
              onPickTab: (_) {},
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('tab_picker_return')), findsNothing);
      expect(find.text('返回选择页签'), findsNothing);
      expect(find.text('当前：$label'), findsNothing);
      // 头像品牌行上移顶替黑条位置（贴页面顶），分类行紧跟其下。
      final heroTop = tester.getTopLeft(find.byType(HomeHero)).dy;
      expect(heroTop, lessThan(1));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 11));
    });
  }

}
