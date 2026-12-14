import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/home_page.dart';
import 'package:fqapp/pages/home_provider.dart';
import 'package:fqapp/services/api_client.dart';
import 'package:fqapp/widgets/home/home_hero.dart';
import 'package:fqapp/widgets/home/pinned_sliver_header.dart';
import 'package:fqapp/widgets/tab_swipe_area.dart';
import 'package:fqapp/widgets/home/home_tab_bar.dart';

/// 首页顶部「影视」tab：短剧与漫剧之间多一个影视 tab，点进去左上角
/// 切换器改切影视站（走影视区站表，含午夜区站，按修为分档过滤），
/// 内容是该站的目录网格，点卡片进现有影视详情页。
void main() {
  /// 一个内置导入影视站（py，builtin），进影视区统一站表；没有真实
  /// 客户端（path 为空），网格应报「该站源当前不可用」，不触网。
  void seedFilmSite() {
    SharedPreferences.setMockInitialValues({
      'juhe_custom_sources': jsonEncode([
        {
          'id': 'seed_testfilm',
          'name': '测试影视',
          'kind': 'pyImport',
          'address': 'testfilm.py',
          'detail': '测试',
          'enabled': true,
          'extra': {'builtin': true, 'contentType': 'video'},
        },
      ]),
      'video_zone_site_id': 'seed_testfilm',
    });
  }

  setUp(seedFilmSite);

  HomeNotifier testNotifier() => HomeNotifier(
    usesLocalTabs: true,
    homepageLoader:
        ({
          int tabType = 2,
          int offset = 0,
          String? sessionId,
        }) async => HomepagePage(
          items: const [],
          nextOffset: null,
          sessionId: null,
        ),
    searchLoader: (query, {int page = 1}) async => const [],
  );

  test('顶栏顺序：影视在短剧与漫剧之间', () {
    final labels = [for (final c in homeCategories) c.label];
    expect(labels, ['推荐', '小说', '短剧', '影视', '漫剧', '漫画', '听书', '网盘']);
    expect(
      labels.indexOf('影视'),
      labels.indexOf('短剧') + 1,
    );
    expect(
      labels.indexOf('影视'),
      labels.indexOf('漫剧') - 1,
    );
  });

  test('本地 tab 表：影视在下标 3，与顶栏一一对应', () {
    expect(HomeNotifier.tabs.indexOf('影视'), 3);
    expect(HomeNotifier.tabs.indexOf('短剧'), 2);
    expect(HomeNotifier.tabs.indexOf('漫剧'), 4);
    expect(HomeNotifier.tabs.indexOf('漫画'), 5);
    expect(HomeNotifier.tabs.indexOf('听书'), 6);
  });

  test('影视 tab 的身份：video 种类、无书城流（站驱动）', () {
    final container = ProviderContainer(
      overrides: [homeProvider.overrideWith(testNotifier)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(homeProvider.notifier);
    final identity = notifier.identityOf(HomeNotifier.tabs.indexOf('影视'));
    expect(identity.name, '影视');
    expect(identity.kind, 'video');
    // 没有对应的书城流：内容不走 provider 的推荐流，走站目录网格。
    expect(identity.tabType, isNull);
  });

  testWidgets('点影视 tab：品牌行副标题切成影视站，点头像弹出影视站切换器', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [homeProvider.overrideWith(testNotifier)],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pumpAndSettle();
    final filmTab = find.byKey(const ValueKey('home_category_3'));
    await tester.ensureVisible(filmTab);
    await tester.pumpAndSettle();
    await tester.tap(filmTab);
    await tester.pumpAndSettle();
    // 副标题显示当前影视站名（不是短剧站名）；站点入口已并入头像，
    // 搜索行左端的药丸随搜索行一起删了。限定在 HomeHero 内，避免与
    // 影视区内容里同名站名重名。
    expect(
      find.descendant(
        of: find.byType(HomeHero),
        matching: find.text('测试影视'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    // 点头像弹出影视站切换器（站表来自影视区统一表）。
    await tester.tap(find.byKey(const Key('home_brand_avatar')));
    await tester.pumpAndSettle();
    expect(find.text('选择站点'), findsOneWidget);
    expect(find.text('测试影视'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点播锁区：无黑底返回条，头像行贴顶，分类行在头像原位', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [homeProvider.overrideWith(testNotifier)],
        child: MaterialApp(
          home: HomePage(
            lockedZoneLabel: '影视',
            tabId: 'film',
            tabPickerIds: const ['home', 'film'],
            onPickTab: (_) {},
          ),
        ),
      ),
    );
    // 站点装载在测试环境不落地（既有影视 tab 用例同因失败），
    // 只泵几帧让锁区对位生效，不等 settle。
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // 顶部黑底白字「返回选择页签 当前：影视」条已删。
    expect(find.byKey(const Key('tab_picker_return')), findsNothing);
    expect(find.text('返回选择页签'), findsNothing);
    expect(find.text('当前：影视'), findsNothing);
    // 头像品牌行上移顶替黑条位置（贴页面顶）。
    final heroTop = tester.getTopLeft(find.byType(HomeHero)).dy;
    expect(heroTop, lessThan(1));
    // 分类胶囊行放到头像行原来的位置：sliver 顺序里紧跟品牌行、
    // 排在胶卷带之前（站点未装载时行高为 0 不建子件，故查
    // sliver 列表顺序而不是渲染位置）。
    final scrollView = tester.widget<CustomScrollView>(
      find.byKey(const Key('home_feed')),
    );
    final slivers = scrollView.slivers;
    int indexOfChild(bool Function(Widget) test) => slivers.indexWhere(
      (sliver) => sliver is PinnedSliverHeader && test(sliver.child),
    );
    final brandIndex = indexOfChild(
      (child) =>
          child is SwipeStationary ||
          find
              .descendant(
                of: find.byWidget(child),
                matching: find.byType(HomeHero),
              )
              .evaluate()
              .isNotEmpty,
    );
    final categoryIndex = indexOfChild(
      (child) => child.key == const Key('film_category_row'),
    );
    expect(brandIndex, greaterThanOrEqualTo(0));
    expect(categoryIndex, brandIndex + 1);
    // 胶卷轮播与视频列表之间一条美化分隔线（用户 2026-12-14
    // 18:28 令）：排在分类行与胶卷带之后、视频网格之前，
    // 渲染出一件。
    final dividerIndex = indexOfChild(
      (child) => child.key == const Key('film_strip_divider'),
    );
    expect(dividerIndex, greaterThan(categoryIndex));
    expect(find.byKey(const Key('film_strip_divider')), findsOneWidget);
    expect(tester.takeException(), isNull);
    // 冲掉页面里 10 秒的待处理定时器，免得用例尾巴报 pending。
    await tester.pump(const Duration(seconds: 11));
  });
}
