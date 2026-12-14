import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/app_variant.dart';
import 'package:fqapp/services/bottom_nav_prefs.dart';
import 'package:fqapp/widgets/editable_bottom_nav_bar.dart';

void main() {
  group('鸿蒙影视实验版变体', () {
    test('正式构建（无 define）零变化', () {
      expect(kHmysTest, isFalse);
      expect(kAppDisplayName, '鸿蒙视界');
      expect(kBottomNavDefaultOrder, kBottomNavFormalOrder);
      expect(kBottomNavDefaultHidden, isEmpty);
    });

    test('实验包名与分区页签对位', () {
      expect(kHmysPackage, 'com.hongmeng.yingshi');
      expect(kHmysZoneTabLabels, {
        'home': '推荐',
        'novel': '小说',
        'film': '影视',
        'comic': '漫画',
        'listen': '听书',
      });
      for (final id in kHmysZoneTabLabels.keys) {
        expect(kBottomNavHmysOrder, contains(id));
      }
      // 小说/短剧/漫画/听书/网盘都在实验底栏里。
      for (final id in ['novel', 'drama', 'comic', 'listen', 'cloud']) {
        expect(kBottomNavHmysOrder, contains(id));
      }
    });

    test('实验底栏默认隐藏演员库/直播/书架，隐藏集照单全收', () {
      const state = BottomNavState(
        order: kBottomNavHmysOrder,
        hidden: {'actress', 'live', 'library'},
      );
      expect(
        bottomNavVisibleIdsFor(state, adultEnabled: true, hmysTest: true),
        ['home', 'novel', 'drama', 'film', 'comic', 'listen', 'cloud', 'mine'],
      );
      // 正式口径守卫不变：直播常驻、18 开演员库必显。
      final formal = bottomNavVisibleIdsFor(state, adultEnabled: true);
      expect(formal, containsAll(['live', 'actress']));
    });

    test('分区页签展示名', () {
      expect(bottomNavTabDef('novel').label, '小说');
      expect(bottomNavTabDef('film').label, '影视');
      expect(bottomNavTabDef('comic').label, '漫画');
      expect(bottomNavTabDef('listen').label, '听书');
    });
  });
}
