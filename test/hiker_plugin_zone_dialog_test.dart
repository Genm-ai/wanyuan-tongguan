import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/idj_plugin_store.dart';
import 'package:fqapp/widgets/site_grid_dialog.dart';

/// 共用区验收（2026-12-05 海阔移植一期）：
/// 插件区里海阔站与原插件站同区共存；海阔条目点选回带 `hiker:`
/// 标记的 id（宿主据此开运行页）；长按海阔条目直接卸载该站
/// （2026-12-15 用户令），分享在编辑态点卡菜单；卸载确认后条目
/// 当场消失进回收站；原插件站条目与点选路径不变（回归）。
/// 海阔仓库真身（落盘）在 hiker_core_chain_test 里验真删；本文件
/// 的卸载/分享走注入回调，验的是弹窗分发本身。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory rootDir;
  late Directory supportDir;
  late IdjPluginStore pluginStore;
  String? dialogResult;
  SiteGridEntry? uninstalledEntry;
  SiteGridEntry? sharedEntry;
  String? clipboardText;

  const hikerEntry = (
    id: 'hiker:abc123def456',
    name: '海阔演示站',
    zone: SiteGridZone.plugin,
    group: SiteGridGroup.video,
  );

  String bundleText() => jsonEncode({
    'manifest': {
      'schema': 1,
      'id': 'com.idj.ext.demo',
      'name': '演示插件',
      'version': '1.0.0',
      'entry': 'main.js',
      'type': 'video',
      'adult': false,
      'capabilities': ['home', 'category', 'detail', 'play'],
      'permissions': {
        'http': ['example.com'],
        'media': ['example.com'],
        'cloudflare': false,
        'storage': false,
        'login': false,
      },
    },
    'files': {'main.js': 'export default {};'},
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    rootDir = Directory.systemTemp.createTempSync('hiker_zone_root');
    supportDir = Directory.systemTemp.createTempSync('hiker_zone_support');
    dialogResult = null;
    uninstalledEntry = null;
    sharedEntry = null;
    clipboardText = null;
    pluginStore = IdjPluginStore(
      preferences: prefs,
      rootDir: rootDir,
      supportDir: supportDir,
      probe: ({required pluginId, required script, required manifest}) async {},
      uriValidator: (_) async {},
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboardText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
    if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
  });

  Widget host() {
    return MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (buttonContext) => TextButton(
              onPressed: () async {
                dialogResult = await showSiteGridDialog(
                  context: buttonContext,
                  sites: const [
                    (
                      id: 'b-video',
                      name: '内置影视',
                      zone: SiteGridZone.builtin,
                      group: SiteGridGroup.video,
                    ),
                    hikerEntry,
                  ],
                  initialZone: SiteGridZone.plugin,
                  enablePluginZone: true,
                  pluginStore: pluginStore,
                  onDeleteSite: deleteSiteGridEntry,
                  enableHikerInPluginZone: true,
                  onUninstallHiker: (entry) async {
                    uninstalledEntry = entry;
                    return true;
                  },
                  onShareHiker: (entry) async {
                    sharedEntry = entry;
                    return '海阔视界规则分享，当前分享的是：小程序￥home_rule￥QUJD￥';
                  },
                );
              },
              child: const Text('打开切换站点'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.text('打开切换站点'));
    await tester.pumpAndSettle();
  }

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 30; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('共用区共存：插件站与海阔站同在插件区', (tester) async {
    await tester.runAsync(() => pluginStore.installBundleText(bundleText()));
    await openDialog(tester);
    await pumpUntilFound(
      tester,
      find.byKey(const ValueKey('site-grid-row-idj_demo')),
    );
    expect(
      find.byKey(const ValueKey('site-grid-row-idj_demo')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('site-grid-row-hiker:abc123def456')),
      findsOneWidget,
    );
    expect(find.text('海阔演示站'), findsWidgets);
    expect(find.text('演示插件'), findsWidgets);
  });

  testWidgets('点海阔条目：弹窗回带 hiker 标记的 id', (tester) async {
    await openDialog(tester);
    final row = find.byKey(const ValueKey('site-grid-row-hiker:abc123def456'));
    await pumpUntilFound(tester, row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(dialogResult, 'hiker:abc123def456');
  });

  testWidgets('回归：点插件站仍回原 id、路径不变', (tester) async {
    await tester.runAsync(() => pluginStore.installBundleText(bundleText()));
    await openDialog(tester);
    final row = find.byKey(const ValueKey('site-grid-row-idj_demo'));
    await pumpUntilFound(tester, row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(dialogResult, 'idj_demo');
  });

  testWidgets('编辑态点海阔条目 → 分享：口令进剪切板并给中文提示', (tester) async {
    await openDialog(tester);
    final row = find.byKey(const ValueKey('site-grid-row-hiker:abc123def456'));
    await pumpUntilFound(tester, row);
    await tester.tap(find.byKey(const ValueKey('site-grid-edit-toggle')));
    // 编辑态站卡抖动动画常驻，pumpAndSettle 永不落定，定步 pump。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('site-grid-hiker-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('site-grid-hiker-share')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(sharedEntry?.id, 'hiker:abc123def456');
    expect(clipboardText, contains('￥home_rule￥'));
    // 剪贴板里是 ￥ 长口令（短码没传上去的回落形），提示如实说长口令。
    expect(find.text('云端短码这次没传上去（网络），已复制长口令，粘贴照样能导入'), findsOneWidget);
  });

  testWidgets('长按海阔条目 → 直接卸载该站：确认后条目当场消失', (tester) async {
    await openDialog(tester);
    final row = find.byKey(const ValueKey('site-grid-row-hiker:abc123def456'));
    await pumpUntilFound(tester, row);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await tester.pumpAndSettle();
    // 不出菜单、不进编辑态：直接弹被按住那个站的卸载确认。
    expect(find.byKey(const ValueKey('site-grid-hiker-menu')), findsNothing);
    expect(
      find.byKey(const ValueKey('site-grid-hiker-uninstall-confirm')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('site-grid-hiker-uninstall-ok')),
    );
    await tester.pumpAndSettle();
    // 进回收站软删：真删回调还没调，列表消失。
    expect(uninstalledEntry, isNull);
    expect(
      find.byKey(const ValueKey('site-grid-row-hiker:abc123def456')),
      findsNothing,
    );
    expect(find.text('「海阔演示站」已移入回收站，可恢复'), findsOneWidget);
  });

  testWidgets('长按插件站不出海阔菜单（分发不串）', (tester) async {
    await tester.runAsync(() => pluginStore.installBundleText(bundleText()));
    await openDialog(tester);
    final row = find.byKey(const ValueKey('site-grid-row-idj_demo'));
    await pumpUntilFound(tester, row);
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('site-grid-hiker-menu')), findsNothing);
    expect(uninstalledEntry, isNull);
    expect(sharedEntry, isNull);
  });
}
