import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/live_sources.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-12-14 群反馈：不导入插件前有直播，导入内置直播/
/// 影视站点合集后直播没了。定根：合集插件库无直播行时
/// 直播就绪判定不认随包内置，自愈删缓存重装整库循环，
/// 内置抽取被拖；残缺抽取又被「非空即就绪」钉住。
/// 本测锁三条：残缺抽取不写清单可重试补齐；无直播行
/// 插件库 + 内置抽齐时不删缓存不重装、内置 28 源常在；
/// sqlSources 被清（导入覆盖）时内置仍在。

class _FakeExecutor implements SiteLibrarySqlExecutor {
  @override
  Future<void> execute(String sql) async {}

  @override
  Future<void> executeBatch(List<String> statements) async {}

  @override
  Future<List<Map<String, Object?>>> query(String sql) async {
    if (sql.contains('FROM schema_meta')) {
      return [
        {'key': 'format', 'value': 'site_library'},
      ];
    }
    if (sql.contains('FROM manifest')) {
      return [
        {'library_version': '20261214'},
      ];
    }
    if (sql.contains('FROM station_code')) return const [];
    if (sql.contains('FROM stations')) {
      return [
        {
          'site_id': 'video1',
          'canon_id': 'video1',
          'name': '影视站一',
          'kind': 'pyImport',
          'zone': 'video',
          'content_type': null,
          'is_adult': 0,
          'sort_order': 1,
          'verify_note': null,
        },
      ];
    }
    return [];
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    LiveSources.resetBuiltinForTest();
    LiveSources.sqlSources = [];
  });

  test('残缺抽取不算就绪、不写清单，重试补齐', () async {
    final dir = await Directory.systemTemp.createTemp('live_shielded_');
    addTearDown(() => dir.delete(recursive: true));
    final roster = jsonEncode({
      'stations': [
        {'siteId': 'livea', 'name': '直播甲', 'kind': 'liveM3u', 'adult': true},
        {'siteId': 'liveb', 'name': '直播乙', 'kind': 'liveM3u', 'adult': true},
      ],
    });
    String sqlFor(List<String> ids) => [
      for (final id in ids)
        'INSERT INTO "station_code" VALUES(\'$id\',\'$id.m3u\','
            '\'#EXTM3U\\n#EXTINF:-1,台\\nhttp://x/1.m3u8\',\'sha\',NULL,NULL,0);',
    ].join();
    var sql = sqlFor(['livea']);
    Future<void> ensure() => LiveSources.ensureBuiltinLoaded(
      assetTextLoader: (_) async => roster,
      assetBytesLoader: (_) async => gzip.encode(utf8.encode(sql)),
      supportDirProvider: () async => dir,
    );

    await ensure();
    expect(LiveSources.assetBuiltin, hasLength(1));
    expect(LiveSources.assetBuiltinExpected, 2);
    expect(LiveSources.assetBuiltinComplete, isFalse);
    expect(
      await File('${dir.path}/live_builtin/manifest.json').exists(),
      isFalse,
    );

    // 重试补齐（测试里清节流账，生产节流 30 秒后自动重试）。
    LiveSources.resetBuiltinForTest();
    sql = sqlFor(['livea', 'liveb']);
    await ensure();
    expect(LiveSources.assetBuiltin, hasLength(2));
    expect(LiveSources.assetBuiltinComplete, isTrue);
    expect(
      await File('${dir.path}/live_builtin/manifest.json').exists(),
      isTrue,
    );
  });

  test('无直播行插件库不屏蔽内置：不删缓存、28 源常在', () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('live_shielded_lib_');
    addTearDown(() => root.delete(recursive: true));
    final libDir = Directory('${root.path}/site_library')
      ..createSync(recursive: true);
    await File('${libDir.path}/site_library.db').writeAsString('DB');

    // 随包内置已抽齐（26 源），插件库站表整表无直播行。
    LiveSources.assetBuiltin = [
      for (var i = 0; i < 26; i++)
        LiveSource(
          id: 'builtin$i',
          name: '内置直播$i',
          description: '内置',
          protocol: LiveProtocol.list,
          endpoints: ['/tmp/builtin$i.m3u'],
          adult: true,
        ),
    ];
    LiveSources.assetBuiltinExpected = 26;
    expect(LiveSources.assetBuiltinComplete, isTrue);

    final service = SiteLibraryService(
      supportDirectoryProvider: () async => root,
      readExecutorFactory: (_) async => _FakeExecutor(),
      assetLoader: (_) async => '[]',
    );
    await service.load();
    expect(service.imported, isTrue);
    expect(service.hasLiveStations, isFalse);
    expect(LiveSources.sqlSources, isEmpty);
    // 内置常驻：sql 侧为空也不影响 28 源。
    expect(LiveSources.builtin, hasLength(28));

    // 已屏蔽存量自愈口径：ensure 不删站表缓存、不重装整库。
    final sentinel = File('${libDir.path}/stations_index.json');
    await sentinel.writeAsString('sentinel');
    await service.ensureLoadedForRead();
    expect(await sentinel.exists(), isTrue);
    expect(LiveSources.builtin, hasLength(28));
    expect(LiveSources.defaultSource.id, 'builtin0');
  });
}
