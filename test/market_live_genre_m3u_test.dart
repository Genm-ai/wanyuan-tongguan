import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/fxp/fxp_package.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/services/live_subscriptions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 市场直播包装不上专项（2026-12-14 用户截图：已装 139，
/// 🔞AV兄弟无码 没装上）：真包 m3u 第二行是 txt 分组行
/// `无码,#genre#`，旧 livePlaylistIsTxt 先认 #genre# 把整份
/// m3u 当 txt 解析、0 频道抛错，安装链吞错只报名字。
/// 成人点播包同病（m3u 内含一行 #genre#）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const genreM3u =
      '#EXTM3U\n'
      '无码,#genre#\n'
      '#EXTINF:-1,频道甲\n'
      'https://example.com/a/index.m3u8\n'
      '#EXTINF:-1,频道乙\n'
      'https://example.com/b/index.m3u8\n';

  tearDown(() {
    PluginMarketStore.downloadBytesForTest = null;
    LiveSubscriptionStore.instance.resetForTest();
  });

  test('m3u 混 #genre# 分组行按 m3u 解析不判 txt', () {
    expect(livePlaylistIsTxt(genreM3u), isFalse);
    final report = parseLivePlaylist(genreM3u, sourceId: 'x');
    expect(report.isTxt, isFalse);
    expect(report.channels, hasLength(2));
    // 纯 txt 仍按 txt。
    const txt = '分组,#genre#\n频道甲,https://example.com/a.m3u8\n';
    expect(livePlaylistIsTxt(txt), isTrue);
    expect(parseLivePlaylist(txt, sourceId: 'y').channels, hasLength(1));
  });

  test('同构真包走市场安装链装上、登记订阅、卸载摘净', () async {
    SharedPreferences.setMockInitialValues({});
    LiveSubscriptionStore.instance.resetForTest();
    final bytes = buildFxpPackageBytes(
      pluginId: 'com.fanren.plugin.live.avxiongdi',
      name: '🔞AV兄弟无码',
      version: '1.0.0',
      stations: const [
        {
          'id': 'm3u_avxiongdi',
          'name': '🔞AV兄弟无码',
          'zone': 'live',
          'contentType': 'live',
          'adult': true,
          'sort': 25,
          'kind': 'liveM3u',
          'file': '20_avxiongdi.m3u',
          'homeUrl': '',
          'ext': '',
        },
      ],
      payloads: [
        (type: 'm3u', name: '20_avxiongdi.m3u', bytes: utf8.encode(genreM3u)),
      ],
    );
    PluginMarketStore.downloadBytesForTest = (_) async => bytes;
    final entry = MarketPluginEntry.fromJson({
      'pluginId': 'com.fanren.plugin.live.avxiongdi',
      'name': '🔞AV兄弟无码',
      'version': '1.0.0',
      'url': 'packages/avxiongdi.exe',
      'format': 'fxp1',
      'sha256': sha256.convert(bytes).toString(),
      'size': bytes.length,
      'stations': 1,
      'category': '直播',
      'updatedAt': '2026-12-02',
    })!;
    final store = PluginMarketStore.instance;
    final outcome = await store.install(entry);
    expect(outcome.ok, isTrue, reason: outcome.message);
    final subs = LiveSubscriptionStore.instance.items;
    expect(subs, hasLength(1));
    expect(subs.single.id, 'market_m3u_avxiongdi');
    expect(subs.single.channelCount, 2);
    expect(subs.single.adult, isTrue);
    expect((await store.installedVersions())[entry.pluginId], '1.0.0');

    final un = await store.uninstall(entry);
    expect(un.ok, isTrue, reason: un.message);
    expect(LiveSubscriptionStore.instance.items, isEmpty);
    expect((await store.installedVersions())[entry.pluginId], isNull);
  });

  test('直播内容坏时失败原因明示不吞错', () async {
    SharedPreferences.setMockInitialValues({});
    LiveSubscriptionStore.instance.resetForTest();
    final bytes = buildFxpPackageBytes(
      pluginId: 'com.fanren.plugin.live.broken',
      name: '坏直播',
      version: '1.0.0',
      stations: const [
        {
          'id': 'm3u_broken',
          'name': '坏直播',
          'zone': 'live',
          'contentType': 'live',
          'adult': false,
          'sort': 1,
          'kind': 'liveM3u',
          'file': 'broken.m3u',
          'homeUrl': '',
          'ext': '',
        },
      ],
      payloads: [
        (type: 'm3u', name: 'broken.m3u', bytes: utf8.encode('不是播放列表')),
      ],
    );
    PluginMarketStore.downloadBytesForTest = (_) async => bytes;
    final entry = MarketPluginEntry.fromJson({
      'pluginId': 'com.fanren.plugin.live.broken',
      'name': '坏直播',
      'version': '1.0.0',
      'url': 'packages/broken.exe',
      'format': 'fxp1',
      'sha256': sha256.convert(bytes).toString(),
      'size': bytes.length,
      'stations': 1,
      'category': '直播',
      'updatedAt': '',
    })!;
    final outcome = await PluginMarketStore.instance.install(entry);
    expect(outcome.ok, isFalse);
    expect(outcome.message, contains('坏直播'));
    expect(outcome.message, contains('频道'));
  });
}
