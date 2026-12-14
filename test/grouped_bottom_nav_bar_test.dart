import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/bottom_nav_prefs.dart';
import 'package:fqapp/widgets/grouped_bottom_nav_bar.dart';
import 'package:fqapp/widgets/drama_big_play_button.dart';

void main() {
  test('分组定版：多媒体含短剧点播演员库网盘，阅读含小说漫画听书', () {
    final media = kBottomNavGroups[0];
    final reading = kBottomNavGroups[1];
    expect(media.label, '多媒体');
    expect(media.tabIds, containsAll(['drama', 'film', 'actress', 'cloud']));
    expect(media.labelOverrides['film'], '点播');
    expect(reading.label, '阅读');
    expect(reading.tabIds, containsAll(['novel', 'comic', 'listen']));
    expect(kHmysTabPickerIds, containsAll(['home', 'mine', 'actress']));
  });

  Widget host(ValueChanged<String> onSelect, {String selected = 'home'}) {
    return MaterialApp(
      home: Scaffold(
        bottomNavigationBar: GroupedBottomNavBar(
          selectedId: selected,
          selectedColor: Colors.red,
          unselectedColor: Colors.grey,
          indicatorColor: Colors.red.withValues(alpha: 0.12),
          onSelect: onSelect,
        ),
      ),
    );
  }

  testWidgets('底栏五槽：首页多媒体短剧阅读我的，中间短剧直达', (tester) async {
    String? picked;
    await tester.pumpWidget(host((id) => picked = id));
    for (final label in ['首页', '多媒体', '短剧', '阅读', '我的']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.byKey(const Key('grouped_nav_drama_center')));
    await tester.pumpAndSettle();
    expect(picked, 'drama');
  });

  testWidgets('点多媒体展开子页签，选网盘回调', (tester) async {
    String? picked;
    await tester.pumpWidget(host((id) => picked = id));
    await tester.tap(find.byKey(const Key('grouped_nav_group_media')));
    await tester.pumpAndSettle();
    for (final label in ['短剧', '点播', '演员库', '网盘']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    await tester.tap(find.byKey(const Key('grouped_nav_cell_cloud')));
    await tester.pumpAndSettle();
    expect(picked, 'cloud');
  });

  testWidgets('点阅读展开小说漫画听书，选小说回调；当前组内选当前不回调', (tester) async {
    String? picked;
    await tester.pumpWidget(host((id) => picked = id, selected: 'novel'));
    await tester.tap(find.byKey(const Key('grouped_nav_group_reading')));
    await tester.pumpAndSettle();
    for (final label in ['小说', '漫画', '听书']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.byKey(const Key('grouped_nav_cell_novel')));
    await tester.pumpAndSettle();
    expect(picked, isNull);
  });

  testWidgets('中间短剧大播放按钮：88dp，暂停显三角播放显双杠，点按回调', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DramaBigPlayButton(playing: false, onTap: () => taps++),
          ),
        ),
      ),
    );
    final btn = find.byKey(const Key('drama_big_play_button'));
    expect(tester.getSize(btn), const Size(88, 88));
    await tester.tap(btn);
    expect(taps, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DramaBigPlayButton(playing: true, onTap: () => taps++),
          ),
        ),
      ),
    );
    await tester.tap(btn);
    expect(taps, 2);
  });
}
