import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/pages/live_page.dart';
import 'package:fqapp/services/live_platform.dart';
import 'package:fqapp/services/live_sleep_timer.dart';
import 'package:fqapp/services/live_sources.dart';
import 'package:fqapp/services/platform_channel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StreamController<dynamic> playerEvents;
  var nextPlayerId = 0;
  var platformLoads = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LiveSleepTimer.instance.cancel();
    platformLoads = 0;
    playerEvents = StreamController<dynamic>.broadcast();
    PlatformChannels.invoke = (channel, method, args) async {
      if (method == 'create') {
        final id = ++nextPlayerId;
        scheduleMicrotask(() {
          playerEvents.add({'playerId': id, 'type': 'created', 'value': 1});
          playerEvents.add({'playerId': id, 'type': 'firstFrame'});
        });
        return <String, dynamic>{'playerId': id};
      }
      return null;
    };
    PlatformChannels.events = (_) => playerEvents.stream;
  });

  tearDown(() async {
    livePlatformsFetcherForTest = null;
    liveChannelsFetcherForTest = null;
    LiveSleepTimer.instance.cancel();
    await playerEvents.close();
    PlatformChannels.invoke = null;
    PlatformChannels.events = null;
  });

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: LivePage()));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> drain(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 31));
  }

  test('错误文案去 Bad state 英文前缀', () {
    expect(liveCleanError(StateError('该分类暂时没有频道')), '该分类暂时没有频道');
    expect(liveCleanError(Exception('x')), 'Exception: x');
  });

  testWidgets('默认分类空自动切有频道分类，不落报错面板', (tester) async {
    livePlatformsFetcherForTest = (_) async {
      platformLoads++;
      return const [
        LivePlatform(id: 'empty', name: '空分类'),
        LivePlatform(id: 'full', name: '有频道分类', count: 1),
      ];
    };
    liveChannelsFetcherForTest = (_, platform) async =>
        platform.id == 'full'
        ? [LiveChannel(title: '频道甲', url: 'https://example.com/a.m3u8')]
        : <LiveChannel>[];
    await pumpPage(tester);
    expect(find.text('这个分类暂时不可用'), findsNothing);
    expect(find.textContaining('Bad state'), findsNothing);
    expect(find.text('频道甲'), findsWidgets);
    await drain(tester);
  });

  testWidgets('分类拉取抛错自动切其他分类', (tester) async {
    livePlatformsFetcherForTest = (_) async => const [
      LivePlatform(id: 'bad', name: '坏分类'),
      LivePlatform(id: 'full', name: '有频道分类', count: 1),
    ];
    liveChannelsFetcherForTest = (_, platform) async {
      if (platform.id == 'bad') throw StateError('该分类暂时没有频道');
      return [LiveChannel(title: '频道乙', url: 'https://example.com/b.m3u8')];
    };
    await pumpPage(tester);
    expect(find.text('这个分类暂时不可用'), findsNothing);
    expect(find.text('频道乙'), findsWidgets);
    await drain(tester);
  });

  testWidgets('全分类空显中文空态，重试真重装源', (tester) async {
    livePlatformsFetcherForTest = (_) async {
      platformLoads++;
      return const [LivePlatform(id: 'empty', name: '空分类')];
    };
    liveChannelsFetcherForTest = (_, _) async => <LiveChannel>[];
    await pumpPage(tester);
    expect(find.textContaining('Bad state'), findsNothing);
    expect(find.text('没有可用频道'), findsOneWidget);
    final before = platformLoads;
    await tester.tap(find.text('重试'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(platformLoads, greaterThan(before));
    await drain(tester);
  });
}
