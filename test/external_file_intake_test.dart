import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/external_file_intake.dart';
import 'package:fqapp/services/local_file_import.dart';
import 'package:fqapp/services/site_category.dart';
import 'package:fqapp/services/site_recycle_bin.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 外部打开导入分流回归（导入核查第二卷）。
///
/// 钉住三件事：
/// 1. intake 分流判定（routeExternalIntakeFile）：每种格式走对
///    现行链——文本类归文本链、.idjplugin 归插件链、库文件归
///    数据库链、本地 .jar 归「给中文说明」路；扩展名缺失/被改
///    时文件头魔数（SQLite/gzip）能把库文件捞回数据库链。
/// 2. .xbpq 后缀文件经文本链内容嗅探能进 XBPQ 路（选择器放行
///    .xbpq 后，判型不能在内容层再把它拒掉）。
/// 3. 认不出的文件在判型层抛出的错误保留原始文件名、是中文
///    说明（外部打开「保留原名＋中文报错」口径的源头）。
void main() {
  group('routeExternalIntakeFile 分流判定', () {
    test('文本类后缀归文本链', () {
      for (final name in [
        'a.py',
        'b.JS',
        'c.json',
        'd.xbpq',
        'e.html',
        'f.htm',
        '无后缀源',
        'g.txt',
      ]) {
        expect(
          routeExternalIntakeFile(name),
          ExternalIntakeRoute.text,
          reason: name,
        );
      }
    });

    test('.idjplugin 归插件链', () {
      expect(
        routeExternalIntakeFile('站点包.idjplugin'),
        ExternalIntakeRoute.idjPlugin,
      );
      expect(
        routeExternalIntakeFile('A.IDJPLUGIN'),
        ExternalIntakeRoute.idjPlugin,
      );
    });

    test('库文件后缀归数据库链', () {
      for (final name in ['库.sql', '库.db', '库.sql.gz', 'backup.gz']) {
        expect(
          routeExternalIntakeFile(name),
          ExternalIntakeRoute.library,
          reason: name,
        );
      }
    });

    test('本地 .jar 归中文说明路', () {
      expect(
        routeExternalIntakeFile('zakatv.jar'),
        ExternalIntakeRoute.localJar,
      );
    });

    test('后缀被改/缺失时靠文件头魔数捞回库文件', () {
      final sqliteHead = utf8.encode('SQLite format 3\x00');
      expect(
        routeExternalIntakeFile('下载文件', head: sqliteHead),
        ExternalIntakeRoute.library,
      );
      expect(
        routeExternalIntakeFile('data.bin', head: sqliteHead),
        ExternalIntakeRoute.library,
      );
      expect(
        routeExternalIntakeFile(
          'data.bin',
          head: const [0x1f, 0x8b, 0x08, 0x00],
        ),
        ExternalIntakeRoute.library,
      );
    });

    test('普通文本头不误判成库文件', () {
      expect(
        routeExternalIntakeFile('data.bin', head: utf8.encode('class Spider')),
        ExternalIntakeRoute.text,
      );
      expect(
        routeExternalIntakeFile('data.bin', head: const []),
        ExternalIntakeRoute.text,
      );
    });
  });

  group('文本链对 .xbpq 与未知文件的口径', () {
    test('.xbpq 后缀的 XBPQ 规则经内容嗅探进 XBPQ 路', () {
      final rule = jsonEncode({
        'base': 'https://example.test',
        'cateUrl': 'https://example.test/list/{cateId}/{catePg}.html',
        '数组': 'div.item',
      });
      expect(
        classifyLocalImportFile('某站规则.xbpq', rule),
        LocalImportKind.jsonXbpq,
      );
    });

    test('认不出的文件报错保留原名且是中文', () {
      expect(
        () => classifyLocalImportFile('乱码文件.xyz', '这不是任何一种源文件'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('乱码文件.xyz'), contains('无法识别')),
          ),
        ),
      );
    });
  });

  group('py 外部分享打开自动进站置顶（2026-12-16 用户令）', () {
    test('pinToTop 挪到全局顺序最前并摘同名隐藏', () {
      final layout = SiteGridLayout(
        order: ['a', 'b', 'c'],
        hiddenDuplicates: {'c', 'z'},
      );
      layout.pinToTop(['c', 'c', '']);
      expect(layout.order, ['c', 'a', 'b']);
      expect(layout.hiddenDuplicates, {'z'});
      // sorted 套在健康/检测排序之后：置顶站组内恒第一，
      // 没排过序的站保原序排后面。
      expect(layout.sorted(['b', 'x', 'c', 'a'], (id) => id), [
        'c',
        'a',
        'b',
        'x',
      ]);
    });

    test('shouldAutoOpenSite 只认成功且带打开目标的结果', () {
      const py = ExternalIntakeResult(
        fileName: 'a.py',
        ok: true,
        message: '已导入并置顶',
        openSiteId: 'py1',
        openSiteName: 'a',
      );
      const other = ExternalIntakeResult(
        fileName: 'b.json',
        ok: true,
        message: '已导入',
        siteIds: ['x1'],
      );
      const failed = ExternalIntakeResult(
        fileName: 'a.py',
        ok: false,
        message: '失败',
        openSiteId: 'py1',
      );
      expect(py.shouldAutoOpenSite, isTrue);
      expect(other.shouldAutoOpenSite, isFalse);
      expect(failed.shouldAutoOpenSite, isFalse);
    });

    test('外部 py 导入成功回传打开目标并置顶，重复分享不堆站', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      SiteRecycleBin.instance.entries.value = const [];
      final temp = await Directory.systemTemp.createTemp('external_py_');
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async =>
            call.method == 'getApplicationSupportDirectory' ? temp.path : null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('juhe/pybridge'),
        (call) async => switch (call.method) {
          'status' => jsonEncode({'available': false}),
          'validate' => jsonEncode({
            'ok': true,
            'hasSpider': true,
            'missing': [],
            'error': '',
          }),
          _ => null,
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel('juhe/pybridge'),
          null,
        );
      });

      const py = '''
class Spider:
    def getName(self):
        return "external-pin"
    def homeContent(self, filter):
        return {"class": [{"type_id": "1", "type_name": "电影"}], "list": []}
    def categoryContent(self, tid, pg, filter, extend):
        return {"list": [], "page": 1, "pagecount": 1, "limit": 20, "total": 0}
    def detailContent(self, ids):
        return {"list": []}
    def searchContent(self, key, quick, pg):
        return {"list": []}
    def playerContent(self, flag, id, vipFlags):
        return {"parse": 0, "url": "https://example.test/a.m3u8", "header": {}}
''';
      final file = File('${temp.path}/external_pin_site.py');
      await file.writeAsString(py);
      // 预置既有顺序：新站置顶后应排到这两个前面。
      await SiteGridLayoutStore.save(
        SiteGridLayout(order: ['other1', 'other2']),
      );

      final first = await ExternalFileIntakeService.instance.importFile(
        name: 'external_pin_site.py',
        path: file.path,
      );
      expect(first.ok, isTrue, reason: first.message);
      expect(first.shouldAutoOpenSite, isTrue);
      expect(first.openSiteName, 'external_pin_site');
      final siteId = first.openSiteId!;
      var layout = await SiteGridLayoutStore.load();
      expect(layout.order.first, siteId);
      expect(layout.order, [siteId, 'other1', 'other2']);

      // 模拟该站被卸载进回收站＋同名隐藏＋顺序沉底后再次分享
      // 同一文件：不重复登记，恢复显示并重新置顶打开同一站。
      await SiteRecycleBin.instance.add(
        SiteRecycleEntry(
          id: siteId,
          name: 'external_pin_site',
          zone: 'import',
          group: 'video',
          origin: '长按卸载',
          deletedAtMs: 1,
        ),
      );
      await SiteGridLayoutStore.save(
        SiteGridLayout(
          order: ['other1', 'other2', siteId],
          hiddenDuplicates: {siteId},
        ),
      );
      final countBefore = SourceRegistry.instance.custom
          .where((e) => e.name == 'external_pin_site')
          .length;
      final second = await ExternalFileIntakeService.instance.importFile(
        name: 'external_pin_site.py',
        path: file.path,
      );
      expect(second.ok, isTrue, reason: second.message);
      expect(second.openSiteId, siteId);
      expect(
        SourceRegistry.instance.custom
            .where((e) => e.name == 'external_pin_site')
            .length,
        countBefore,
      );
      layout = await SiteGridLayoutStore.load();
      expect(layout.order.first, siteId);
      expect(layout.hiddenDuplicates, isNot(contains(siteId)));
      expect(SiteRecycleBin.instance.ids, isNot(contains(siteId)));
    });
  });
}
