import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/idj_plugin_store.dart';
import 'package:fqapp/widgets/plugin_zone_view.dart';
import 'package:fqapp/widgets/site_grid_dialog.dart';

/// 市场装完找不到站点回归（2026-12-15 用户截图：已安装 14 个，
/// 切站弹窗里找不到）：市场 py/jar 单站包登记进插件区后，进弹窗
/// 的插件区对账只按 idj 已装清单+海阔清单重算，把市场行整批
/// 抹掉。修后对账保留市场/插件库行，扩展区能看到、能点开。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SiteGridEntry entry(String id, String name, SiteGridZone zone) =>
      (id: id, name: name, zone: zone, group: SiteGridGroup.video);

  test('对账合并：市场行保留，idj/海阔以新清单为准', () {
    final merged = mergePluginZoneEntries(
      current: [
        entry('import_7', '黄色仓库', SiteGridZone.plugin),
        entry('plugin:seed_x', '插件库站', SiteGridZone.plugin),
        entry('idj_old', '已卸 idj', SiteGridZone.plugin),
        entry('hiker:old', '已卸海阔', SiteGridZone.plugin),
        entry('b-video', '内置影视', SiteGridZone.builtin),
      ],
      fresh: [
        entry('idj_new', '新 idj', SiteGridZone.plugin),
        entry('hiker:new', '新海阔', SiteGridZone.plugin),
      ],
      isHikerId: (id) => id.startsWith('hiker:'),
    );
    expect(merged.map((e) => e.id), [
      'import_7',
      'plugin:seed_x',
      'idj_new',
      'hiker:new',
    ]);
  });

  testWidgets('弹窗扩展区能看到市场装的站并点开', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final rootDir = Directory.systemTemp.createTempSync('findable_root');
    final supportDir = Directory.systemTemp.createTempSync('findable_support');
    addTearDown(() {
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
      if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
    });
    final store = IdjPluginStore(
      preferences: prefs,
      rootDir: rootDir,
      supportDir: supportDir,
      probe: ({required pluginId, required script, required manifest}) async {},
      uriValidator: (_) async {},
    );
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await showSiteGridDialog(
                  context: context,
                  sites: [
                    entry('b-video', '内置影视', SiteGridZone.builtin),
                    entry('import_7', '黄色仓库', SiteGridZone.plugin),
                  ],
                  initialZone: SiteGridZone.plugin,
                  enablePluginZone: true,
                  pluginStore: store,
                );
              },
              child: const Text('打开切换站点'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开切换站点'));
    // 插件区对账是真异步（文件 IO），等它跑完再断言站还在。
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.textContaining('本区 1 个站点在成人区').evaluate().isNotEmpty && i > 5) {
        break;
      }
    }
    // 区签只数当前档（2026-12-15 用户截图：普通档扩展区列表
    // 44 个、区签显 415）：成人站归成人区，普通档扩展区显 0，
    // 空态指明去成人区；切过去计数变 1、能看到站。
    expect(find.text('扩展区（0）'), findsOneWidget);
    expect(find.textContaining('本区 1 个站点在成人区'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('site-grid-adult-adult')));
    await tester.pumpAndSettle();
    expect(find.text('扩展区（1）'), findsOneWidget);
    expect(find.text('黄色仓库'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('site-grid-row-import_7')));
    await tester.pumpAndSettle();
    expect(picked, 'import_7');
  });
}
