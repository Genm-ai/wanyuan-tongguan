import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/pages/music_page.dart';
import 'package:fqapp/services/bottom_nav_prefs.dart';
import 'package:fqapp/services/drama_playback.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/music_library_store.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:fqapp/widgets/editable_bottom_nav_bar.dart';
import 'package:fqapp/widgets/test_nav_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeMusicClient extends DramaSiteContentClient {
  @override
  Future<List<DramaSiteCategory>> categories() async => const [
    DramaSiteCategory('hot', '热门'),
    DramaSiteCategory('classic', '经典'),
  ];

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async {
    return DramaSiteCatalogPage(
      items: [
        DramaSiteItem(
          id: 'song-$categoryId',
          title: categoryId == 'classic' ? '经典老歌' : '热门歌曲',
          cover: '',
          remark: '歌手甲',
        ),
      ],
      hasMore: false,
    );
  }

  @override
  Future<List<DramaSiteItem>> search(String query) async => [
    DramaSiteItem(id: 'found', title: '搜到：$query', cover: '', remark: '歌手乙'),
  ];

  @override
  Future<DramaSiteDetail> detail(String seriesId) async => DramaSiteDetail(
    id: seriesId,
    title: '详情',
    cover: '',
    synopsis: '',
    episodes: const [],
  );

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async =>
      const DramaPlaySource(url: 'https://example.invalid/song.mp3');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('音乐页签双版导航都可达', () {
    expect(kBottomNavHmysOrder, contains('music'));
    expect(kBottomNavFormalOrder, contains('music'));
    expect(bottomNavGroupFor('music')?.id, 'media');
    expect(kHmysTabPickerIds, contains('music'));
    expect(TestNavCore.tabIds, contains('music'));
    expect(bottomNavTabDef('music').label, '音乐');
  });

  test('点歌队列去重、移动、落盘往返', () async {
    const a = MusicTrack(
      title: '甲歌',
      siteId: 'm1',
      siteName: '音乐源',
      itemId: 'a',
    );
    const b = MusicTrack(title: '乙歌', localPath: '/tmp/b.mp3');
    final first = enqueueMusicTrack(const [], a);
    expect(first.added, isTrue);
    final duplicate = enqueueMusicTrack(first.queue, a);
    expect(duplicate.added, isFalse);
    expect(duplicate.queue, hasLength(1));
    expect(moveMusicTrack([a, b], 1, -1).first.title, '乙歌');
    expect(isMusicLocalFileName('伴奏.MP4'), isTrue);
    expect(isMusicLocalFileName('说明.txt'), isFalse);
    expect(musicLocalTitle('夜曲.mp3'), '夜曲');

    SharedPreferences.setMockInitialValues({});
    final store = MusicLibraryStore();
    await store.save(
      const MusicLibraryState(queue: [a], favorites: [b], localTracks: [b]),
    );
    final loaded = await store.load();
    expect(loaded.queue.single.key, a.key);
    expect(loaded.favorites.single.key, b.key);
    expect(loaded.localTracks.single.localPath, '/tmp/b.mp3');
  });

  testWidgets('竖屏点歌台：分类、搜索、点歌、收藏、已点队列', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    MusicTrack? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: MusicPage(
          entriesLoader: () async => const [
            SourceEntry(
              id: 'm1',
              name: '测试音乐源',
              kind: SourceKind.pyImport,
              extra: {'contentType': 'music'},
            ),
          ],
          clientResolver: (_) async => _FakeMusicClient(),
          store: MusicLibraryStore(),
          trackOpener: (_, track) async => opened = track,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('音乐'), findsOneWidget);
    expect(find.text('竖屏点歌台'), findsOneWidget);
    // 顶部黑底「返回选择页签」条各区已删，音乐页不得回来。
    expect(find.byKey(const Key('tab_picker_return')), findsNothing);
    expect(find.text('返回选择页签'), findsNothing);
    expect(find.text('热门歌曲'), findsOneWidget);
    expect(find.byKey(const ValueKey('music_category_hot')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('music_category_classic')));
    await tester.pumpAndSettle();
    expect(find.text('经典老歌'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('music_search_field')),
      '夜曲',
    );
    await tester.tap(find.byKey(const ValueKey('music_search_button')));
    await tester.pumpAndSettle();
    expect(find.text('搜到：夜曲'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('music_enqueue_site:m1:found')));
    await tester.pumpAndSettle();
    expect(find.text('已点 1'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('music_favorite_site:m1:found')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('music_section_queue')));
    await tester.pumpAndSettle();
    expect(find.text('共 1 首'), findsOneWidget);
    expect(find.text('搜到：夜曲'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('music_play_site:m1:found')));
    await tester.pumpAndSettle();
    expect(opened?.title, '搜到：夜曲');

    await tester.tap(find.byKey(const ValueKey('music_section_favorites')));
    await tester.pumpAndSettle();
    expect(find.text('搜到：夜曲'), findsOneWidget);
  });

  testWidgets('没有音乐源时本地歌曲可导入点歌', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        home: MusicPage(
          entriesLoader: () async => const [],
          store: MusicLibraryStore(),
          localPicker: () async => const [
            MusicTrack(title: '本地夜曲', localPath: '/tmp/night.mp3'),
          ],
          trackOpener: (_, _) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('还没有本地歌曲'), findsOneWidget);
    await tester.tap(find.text('导入本地歌曲').last);
    await tester.pumpAndSettle();
    expect(find.text('本地夜曲'), findsOneWidget);
    expect(find.text('本地歌曲'), findsWidgets);
  });
}
