import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/site_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('站点库装载单飞：并发调用共用同一程不撞库', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('coll_12100_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    var assetLoads = 0;
    final service = SiteLibraryService(
      supportDirectoryProvider: () async => root,
      assetLoader: (_) async {
        assetLoads++;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return '[]';
      },
    );
    final a = service.ensureBundledSiteLibraryLoaded();
    final b = service.ensureBundledSiteLibraryLoaded();
    final c = service.ensureBundledSiteLibraryLoaded();
    expect(identical(a, b), isTrue);
    expect(identical(b, c), isTrue);
    await Future.wait([a, b, c]);
    // 单飞只跑一程：资产最多被读一程的次数（无单飞三路并发
    // 同写 tmp/同开库互相等锁，装载弹窗卡住不消失）。
    expect(assetLoads, lessThanOrEqualTo(2));
  });
}
