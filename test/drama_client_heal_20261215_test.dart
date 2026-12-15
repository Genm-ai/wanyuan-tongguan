// 短剧区 95% 打不开定根回归（2026-12-15 用户截图 5 站全
// 「该站源当前不可用」）：
// - 种子 py 行残缺（path 空，名单兜底行/代码落盘失败行）时
//   backing 不许被它挡住，同站 jar 行要兜底；
// - 站点库行带 sqlCanon 不带 seedId，站表去重认 sqlCanon，
//   同名站不列两遍；
// - 直达残行 clientFor 换平行好行，不直接回 null。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/builtin_site_modules.dart';
import 'package:fqapp/services/source_registry.dart';

SourceEntry _py(String id, String name, String path, String canon) =>
    SourceEntry(
      id: id,
      name: name,
      kind: SourceKind.pyImport,
      address: '$canon.py',
      detail: '',
      extra: {
        'path': path,
        'ext': '',
        'contentType': 'video',
        'sqlManaged': true,
        'sqlCanon': canon,
      },
    );

SourceEntry _jar(String key, String name, String canon) => SourceEntry(
  id: 'jar:zakatv:$key',
  name: name,
  kind: SourceKind.jarImport,
  address: 'assets/jars/zakatv.jar',
  detail: '',
  extra: {
    'configId': 'zakatv',
    'className': 'com.github.catvod.spider.$key',
    'jarUrl': 'asset:assets/jars/zakatv.jar',
    'md5': '',
    'ext': '',
    'contentType': 'video',
    'sqlManaged': true,
    'sqlCanon': canon,
  },
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'juhe_sql_builtin_migration_v1': true,
    });
    BuiltinSiteModules.loadFromJson(
      '{"sites":[{"id":"hgtvim","name":"🔞黄果短剧HGTV",'
      '"categories":[{"id":"all","name":"全部"}],"zone":"drama"}]}',
    );
    await SourceRegistry.instance.load();
  });

  test('种子行残缺时 backing 换 jar 行，站表只列裸站一次', () {
    SourceRegistry.instance.debugSetCustomForTest([
      _py('seed_hgtvim', '🔞黄果短剧HGTV', '', 'hgtvim'),
      _jar('ZakaHgtvim', '🔞黄果短剧HGTV', 'hgtvim'),
    ]);
    final registry = SourceRegistry.instance;
    expect(
      registry.backingEntryForDramaSite('hgtvim')?.id,
      'jar:zakatv:ZakaHgtvim',
    );
    expect(registry.hasDramaContentClient('hgtvim'), isTrue);
    final ids = [
      for (final site in registry.visibleShortDramaSites(
        types: {ContentType.video, ContentType.mixed},
      ))
        site.id,
    ];
    expect(ids.where((id) => id == 'hgtvim').length, 1);
    expect(ids.contains('seed_hgtvim'), isFalse);
    expect(ids.contains('jar:zakatv:ZakaHgtvim'), isFalse);
  });

  test('直达残缺种子行 clientFor 换 jar 平行行不回 null', () async {
    SourceRegistry.instance.debugSetCustomForTest([
      _py('seed_hgtvim', '🔞黄果短剧HGTV', '', 'hgtvim'),
      _jar('ZakaHgtvim', '🔞黄果短剧HGTV', 'hgtvim'),
    ]);
    expect(await SourceRegistry.instance.clientFor('seed_hgtvim'), isNotNull);
    expect(await SourceRegistry.instance.clientFor('hgtvim'), isNotNull);
  });

  test('种子行完好时仍优先 py 行', () {
    SourceRegistry.instance.debugSetCustomForTest([
      _py('seed_hgtvim', '🔞黄果短剧HGTV', '/tmp/hgtvim.py', 'hgtvim'),
      _jar('ZakaHgtvim', '🔞黄果短剧HGTV', 'hgtvim'),
    ]);
    expect(
      SourceRegistry.instance.backingEntryForDramaSite('hgtvim')?.id,
      'seed_hgtvim',
    );
  });
}
