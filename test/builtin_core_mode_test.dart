import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/builtin_core_mode.dart';
import 'package:fqapp/services/builtin_site_modules.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:fqapp/services/source_registry.dart';

/// 2026-12-09 定版：内置只留番茄红果，核心从市场安装切换。
/// 空壳默认 / 装核心全开 / 卸核心回空壳；听读不动；
/// 市场 py/jar/海阔/合集装卸接桥。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SiteLibraryStation station(String id, String type, String name) =>
      SiteLibraryStation(
        siteId: 'seed_$id',
        canonId: id,
        name: name,
        kind: 'pyImport',
        zone: type,
        contentType: type,
        isAdult: true,
        sortOrder: 0,
        fileName: '$id.py',
        codeFilePath: '/tmp/none/$id.py',
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BuiltinCoreMode.debugHmysTestOverride = null;
    BuiltinCoreMode.debugSetInstalled(false);
    SourceRegistry.instance.debugResetForTest();
    SourceRegistry.instance.debugSqlImportedOverride = true;
    SourceRegistry.instance.debugSqlStationsOverride = [
      station('film1', 'video', '影视站一'),
      station('short1', 'drama', '某短剧站'),
      station('novel1', 'novel', '某小说站'),
      station('comic1', 'comic', '某漫画站'),
      station('audio1', 'audio', '某听书站'),
    ];
    BuiltinSiteModules.loadFromJson(
      jsonEncode({
        'sites': [
          {'id': 'original', 'name': '番茄短剧', 'zone': 'short'},
          {'id': 'hongguo', 'name': '红果', 'zone': 'short'},
          {'id': 'hgtvmirror', 'name': '红果镜像', 'zone': 'short'},
          {'id': 'hgdj', 'name': '黄果短剧', 'zone': 'drama'},
          {'id': 'dj91', 'name': '91短剧', 'zone': 'drama'},
        ],
      }),
    );
  });

  tearDown(() {
    BuiltinCoreMode.debugHmysTestOverride = null;
    BuiltinCoreMode.debugSetInstalled(false);
    SourceRegistry.instance.debugResetForTest();
  });

  test('空壳默认：内置站表只剩番茄红果，摘除站不可达', () {
    final ids = {for (final s in dramaSites) s.id};
    expect(ids, {'original', 'hongguo', 'hgtvmirror'});
    expect(SourceRegistry.instance.isBuiltinEnabled('original'), isTrue);
    expect(SourceRegistry.instance.isBuiltinEnabled('hgdj'), isFalse);
    expect(SourceRegistry.instance.hasDramaContentClient('dj91'), isFalse);
  });

  test('空壳：站点库影视/短剧行不登记，听读照常', () async {
    await SourceRegistry.instance.syncSqlSites();
    final ids = {for (final e in SourceRegistry.instance.custom) e.id};
    expect(ids.contains('seed_film1'), isFalse);
    expect(ids.contains('seed_short1'), isFalse);
    expect(ids.contains('seed_novel1'), isTrue);
    expect(ids.contains('seed_comic1'), isTrue);
    expect(ids.contains('seed_audio1'), isTrue);
  });

  test('装核心全开、卸核心回空壳（即时对账）', () async {
    await BuiltinCoreMode.setInstalled(true);
    await SourceRegistry.instance.refreshAfterCoreModeChange();
    var ids = {for (final e in SourceRegistry.instance.custom) e.id};
    expect(ids.contains('seed_film1'), isTrue);
    expect(ids.contains('seed_short1'), isTrue);
    expect(
      {for (final s in dramaSites) s.id},
      containsAll(['original', 'hongguo', 'hgdj', 'dj91']),
    );

    await BuiltinCoreMode.setInstalled(false);
    await SourceRegistry.instance.refreshAfterCoreModeChange();
    ids = {for (final e in SourceRegistry.instance.custom) e.id};
    expect(ids.contains('seed_film1'), isFalse);
    expect(ids.contains('seed_novel1'), isTrue);
    expect({for (final s in dramaSites) s.id}, {
      'original',
      'hongguo',
      'hgtvmirror',
    });
  });

  test('影视合集解锁后空壳也能登记影视行（市场接桥）', () async {
    await SourceRegistry.instance.setFilmSitesUnlocked(true);
    final ids = {for (final e in SourceRegistry.instance.custom) e.id};
    expect(ids.contains('seed_film1'), isTrue);
    expect(ids.contains('seed_short1'), isTrue);
  });

  test('实验版源要内置：没装核心包内置站也全开直接可用', () async {
    // 实验版新包名全新数据：核心标记空、影视合集没解锁，
    // 内置源仍须直接显示（用户 2026-12-14 18:35 令）。
    BuiltinCoreMode.debugHmysTestOverride = true;
    BuiltinCoreMode.debugSetInstalled(false);
    expect(BuiltinCoreMode.isCoreInstalled, isTrue);
    expect(BuiltinCoreMode.isShell, isFalse);
    expect(BuiltinCoreMode.allowsBundledModule('hgdj'), isTrue);
    expect(
      BuiltinCoreMode.allowsLibraryContentType('video', filmUnlocked: false),
      isTrue,
    );
    expect(
      {for (final s in dramaSites) s.id},
      containsAll(['original', 'hongguo', 'hgdj', 'dj91']),
    );
    expect(SourceRegistry.instance.isBuiltinEnabled('hgdj'), isTrue);
    await SourceRegistry.instance.syncSqlSites();
    final ids = {for (final e in SourceRegistry.instance.custom) e.id};
    expect(ids.contains('seed_film1'), isTrue);
    expect(ids.contains('seed_short1'), isTrue);
  });

  test('核心包条目判定：内核类 sitemod 可安装', () {
    final e = MarketPluginEntry.fromJson({
      'pluginId': 'com.fanren.plugin.sitemod.core',
      'name': '内置核心',
      'version': '1.0.0',
      'url': 'packages/builtin-core-sitemod-1.0.0.zip',
      'format': 'sitemod',
      'sha256': 'a' * 64,
      'size': 1,
      'stations': 68,
      'category': '内核',
    })!;
    expect(e.isCorePackage, isTrue);
    expect(e.isSiteModule, isTrue);
    expect(e.installable, isTrue);
  });

  test('海阔市场包可安装', () {
    final e = MarketPluginEntry.fromJson({
      'pluginId': 'com.fanren.plugin.hiker.jable',
      'name': 'Jable',
      'version': '1.0.0',
      'url': 'packages/jable.exe',
      'format': 'fxp1',
      'sha256': 'a' * 64,
      'size': 1,
      'stations': 1,
      'category': '海阔',
    })!;
    expect(e.installable, isTrue);
    expect(e.unsupportedReason, isEmpty);
  });
}
