import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/models/homepage_page.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/pages/drama_page.dart';
import 'package:fqapp/pages/home_provider.dart';
import 'package:fqapp/services/drama_sites.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('全屏流保留成人与原始短剧，没有推荐看剧漫剧', () {
    final channels = hmysFullscreenChannels();
    expect([for (final c in channels) c.label], ['成人', '短剧', '最近', '收藏']);
    expect(channels[0].source, DramaChannelSource.adultFeed);
    expect(channels[1].source, DramaChannelSource.feed);
    expect(channels[0].playsInline, isTrue);
    expect(channels[1].playsInline, isTrue);
  });

  test('短剧页签频道条是当前站点分类', () {
    final channels = hmysSiteCategoryChannels(const [
      DramaSiteCategory('a', '精选短剧'),
      DramaSiteCategory('b', '热播漫剧'),
    ]);
    expect([for (final c in channels) c.label], ['精选短剧', '热播漫剧']);
    expect(channels.first.siteCategoryId, 'a');
    expect(channels.first.playsInline, isFalse);
  });

  testWidgets('实验版短剧页签顶部头像行+站点分类，不显全屏流分类', (tester) async {
    SharedPreferences.setMockInitialValues({});
    DramaSitePreferences.reset();
    final site = dramaSiteById(DramaSitePreferences.selectedId);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dramaProvider.overrideWith(
            () => HomeNotifier(
              initialTabIndex: dramaTabIndex,
              homepageLoader:
                  ({
                    int tabType = 2,
                    int offset = 0,
                    String? sessionId,
                  }) async => const HomepagePage(
                    items: <MediaItem>[],
                    nextOffset: null,
                    sessionId: null,
                  ),
              searchLoader: (query, {int page = 1}) async => const [],
            ),
          ),
        ],
        child: const MaterialApp(
          home: DramaPage(hmysTestOverride: true, active: true),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // 头像行整行：头像+品牌+搜索/刷新/宫格
    expect(find.byKey(const Key('home_brand_avatar')), findsOneWidget);
    expect(find.byKey(const Key('home_brand_search')), findsOneWidget);
    expect(find.byKey(const Key('home_brand_refresh')), findsOneWidget);
    expect(find.byKey(const Key('home_brand_category')), findsOneWidget);
    expect(find.text(site.name), findsWidgets);
    // 分类条是站点分类
    final stripTexts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('drama_channel_strip')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .toList();
    expect(stripTexts, [for (final c in site.categories) c.displayName]);
  });
}
