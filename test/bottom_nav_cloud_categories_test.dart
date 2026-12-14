import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/cloud_drive/cloud_tab_page.dart';
import 'package:fqapp/services/bottom_nav_prefs.dart';
import 'package:fqapp/widgets/editable_bottom_nav_bar.dart';
import 'package:fqapp/widgets/home/home_tab_bar.dart';

void main() {
  test('网盘进底部导航栏且标签为网盘', () {
    expect(kBottomNavDefaultOrder, contains('cloud'));
    expect(bottomNavTabDef('cloud').label, '网盘');
  });

  test('网盘页顶部只显网盘分类，其他区分类不可见', () {
    expect(CloudTabPage.categories, ['多媒体', '自动化离线', '账号管理']);
    for (final other in ['短剧', '影视', '小说', '漫画', '听书']) {
      expect(CloudTabPage.categories, isNot(contains(other)));
    }
  });

  test('首页顶部不再挂网盘档（已移底栏）', () {
    expect(
      homeCategories.map((c) => c.label),
      isNot(contains(panHomeCategoryLabel)),
    );
  });
}
