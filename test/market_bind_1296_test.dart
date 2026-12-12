import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/actress_db_market.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';

String _indexJson() => jsonEncode({
  'name': '插件市场',
  'minShellVersion': 20261296,
  'plugins': [
    {
      'pluginId': 'com.fanren.plugin.data.actress_db',
      'name': '女优库数据库',
      'version': '20261212slim3hsck',
      'url': 'https://example.com/actress_db.exe',
      'format': 'fxp1',
      'sha256': '',
      'size': 1,
      'stations': 0,
      'category': '模块',
      'updatedAt': '2026-12-12',
    },
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    PluginMarketStore.shellVersionCodeForTest = null;
    ActressDbMarketImport.authAllowedForTest = null;
  });

  test('版本门判定与文案', () {
    expect(
      marketShellBlocked(minShellVersion: 20261296, shellVersionCode: 20261295),
      isTrue,
    );
    expect(
      marketShellBlocked(minShellVersion: 20261296, shellVersionCode: 20261296),
      isFalse,
    );
    expect(
      marketShellBlocked(minShellVersion: 0, shellVersionCode: 20261295),
      isFalse,
    );
    expect(shellVersionNameOf(20261296), '2026.12.96');
    expect(marketUpgradeMessage(20261296), contains('v2026.12.96'));
  });

  test('旧版壳市场整页锁：条目不下发、安装被挡', () async {
    SharedPreferences.setMockInitialValues({
      'fxp_market_cache_v1': _indexJson(),
    });
    PluginMarketStore.shellVersionCodeForTest = 20261295;
    final store = PluginMarketStore.instance;
    final entries = await store.load();
    expect(entries, isEmpty);
    expect(store.minShellVersion, 20261296);
    expect(store.blockedMessage, contains('请先升级到最新版'));
    final outcome = await store.install(
      const MarketPluginEntry(
        pluginId: 'com.fanren.plugin.py.x',
        name: 'x',
        version: '1.0.0',
        url: 'https://example.com/x.exe',
        format: 'fxp1',
        sha256: '',
        size: 1,
        stations: 1,
        category: '影视',
        updatedAt: '2026-12-12',
      ),
    );
    expect(outcome.ok, isFalse);
    expect(outcome.message, contains('请先升级'));
  });

  test('最新版壳市场正常下发条目', () async {
    SharedPreferences.setMockInitialValues({
      'fxp_market_cache_v1': _indexJson(),
    });
    PluginMarketStore.shellVersionCodeForTest = 20261296;
    final store = PluginMarketStore.instance;
    final entries = await store.load();
    expect(entries, hasLength(1));
    expect(store.blockedMessage, isEmpty);
  });

  test('在线库绑鉴权：未通过鉴权不能在线导入', () async {
    ActressDbMarketImport.authAllowedForTest = false;
    await expectLater(
      ActressDbMarketImport.loadOnlineEntry(
        entriesLoader: () async => const [
          MarketPluginEntry(
            pluginId: 'com.fanren.plugin.data.actress_db',
            name: '女优库数据库',
            version: '20261212slim3hsck',
            url: 'https://example.com/actress_db.exe',
            format: 'fxp1',
            sha256: '',
            size: 1,
            stations: 0,
            category: '模块',
            updatedAt: '2026-12-12',
          ),
        ],
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('未通过 TG 鉴权'),
        ),
      ),
    );
  });

  test('在线库两道门都过才放行', () async {
    ActressDbMarketImport.authAllowedForTest = true;
    final entry = await ActressDbMarketImport.loadOnlineEntry(
      entriesLoader: () async => const [
        MarketPluginEntry(
          pluginId: 'com.fanren.plugin.data.actress_db',
          name: '女优库数据库',
          version: '20261212slim3hsck',
          url: 'https://example.com/actress_db.exe',
          format: 'fxp1',
          sha256: '',
          size: 1,
          stations: 0,
          category: '模块',
          updatedAt: '2026-12-12',
        ),
      ],
    );
    expect(entry, isNotNull);
    expect(entry!.version, '20261212slim3hsck');
  });
}
