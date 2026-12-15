// 多线程刮削批（2026-12-15 用户令「多线程刮削」）：
// - 站门：同站取数多路并行（旧站锁罩整段取数实际 1 路）、
//   起始间隔仍按限速档排开、单站在途上限、本地库并行；
// - 退避：普通抛错重试带退避、撞限流整站槽位后推；
// - 发现：列夹多路并行＋流水线喂刮（不等本页刮完才翻页）、
//   列取起始按 pageDelay 全局排开防 115 限流；
// - 并发档位：默认 6、落盘往返、老存档无键读默认、夹取、
//   队列运行时改档立即多起工人、设置页档位落盘。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/pan_scrape_adapter.dart';
import 'package:fqapp/cloud_drive/pan_scrape_ad_disposal.dart';
import 'package:fqapp/cloud_drive/pan_scrape_auto_queue.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_identify.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_scrape_service.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings_page.dart';

Future<void> settle([int turns = 60]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _SiteAdapter extends PanScrapeAdapter {
  _SiteAdapter(this._id, this._handler);
  final String _id;
  final Future<PanScrapedMeta?> Function(PanScrapeContext ctx) _handler;
  int calls = 0;
  int inFlight = 0;
  int maxInFlight = 0;

  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs[_id]!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    calls++;
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      return await _handler(ctx);
    } finally {
      inFlight--;
    }
  }
}

const _metaOk = PanScrapedMeta(
  title: '刮到的标题',
  cover: 'https://img.example/cover.jpg',
  sourceSite: 'javdb',
);

PanScrapeService _service({
  required Map<String, PanScrapeAdapter> adapters,
  required String onlySite,
  int concurrency = 6,
  List<Duration>? slept,
  int Function()? nowMs,
  PanAvatarFiller? avatarFiller,
}) {
  return PanScrapeService(
    settings: PanScrapeDefaults.settings.copyWith(
      enabledSites: {onlySite},
      concurrency: concurrency,
    ),
    adapters: adapters,
    cache: PanScrapeMemoryCache(nowMs: nowMs),
    sleeper: (d) async => slept?.add(d),
    nowMs: nowMs,
    avatarFiller: avatarFiller,
  );
}

void main() {
  group('站门多路并行（旧站锁实际 1 路）', () {
    test('同站 4 路取数同时在途，起始间隔仍按 2 秒档排开', () async {
      final slept = <Duration>[];
      final gate = Completer<void>();
      final javdb = _SiteAdapter('javdb', (_) async {
        await gate.future;
        return _metaOk;
      });
      final service = _service(
        adapters: {'javdb': javdb},
        onlySite: 'javdb',
        slept: slept,
        nowMs: () => 1000000,
      );
      final runs = [
        for (var i = 1; i <= 4; i++)
          service.scrape(panIdentify('SSIS-00$i x.mkv'), itemKey: 'k$i'),
      ];
      await settle();
      // 取数并行：4 路都已进站（旧口径只有 1 路、其余等锁）。
      expect(javdb.calls, 4);
      expect(javdb.maxInFlight, 4);
      // 起始槽位排开：第 1 路不等，其后依次等 2/4/6 秒。
      expect(slept, [
        const Duration(seconds: 2),
        const Duration(seconds: 4),
        const Duration(seconds: 6),
      ]);
      gate.complete();
      final outcomes = await Future.wait(runs);
      expect(outcomes.every((o) => o.complete), isTrue);
    });

    test('单站在途上限 4：并发档 12 也不把同一站打爆', () async {
      final gates = <Completer<void>>[];
      final javdb = _SiteAdapter('javdb', (_) async {
        final gate = Completer<void>();
        gates.add(gate);
        await gate.future;
        return _metaOk;
      });
      final service = _service(
        adapters: {'javdb': javdb},
        onlySite: 'javdb',
        concurrency: 12,
        nowMs: () => 1000000,
      );
      final runs = [
        for (var i = 1; i <= 6; i++)
          service.scrape(panIdentify('SSIS-00$i x.mkv'), itemKey: 'k$i'),
      ];
      await settle();
      expect(javdb.calls, 4);
      gates.first.complete();
      await settle();
      expect(javdb.calls, 5);
      for (final gate in gates) {
        if (!gate.isCompleted) gate.complete();
      }
      await settle();
      for (final gate in gates) {
        if (!gate.isCompleted) gate.complete();
      }
      await Future.wait(runs);
      expect(javdb.maxInFlight, 4);
    });

    test('本地库零间隔并行：6 路同时在途、无等待', () async {
      final slept = <Duration>[];
      final gate = Completer<void>();
      final local = _SiteAdapter('local', (_) async {
        await gate.future;
        return const PanScrapedMeta(
          title: 't',
          cover: 'c',
          sourceSite: 'local',
        );
      });
      final service = _service(
        adapters: {'local': local},
        onlySite: 'local',
        slept: slept,
        nowMs: () => 1000000,
      );
      final runs = [
        for (var i = 1; i <= 6; i++)
          service.scrape(panIdentify('SSIS-00$i x.mkv'), itemKey: 'k$i'),
      ];
      await settle();
      expect(local.calls, 6);
      expect(local.maxInFlight, 6);
      expect(slept, isEmpty);
      gate.complete();
      await Future.wait(runs);
    });

    test('女优头像补缺并行：3 个名字同时在补', () async {
      final gate = Completer<void>();
      var started = 0;
      final local = _SiteAdapter(
        'local',
        (_) async => const PanScrapedMeta(
          title: 't',
          cover: 'c',
          actresses: ['甲', '乙', '丙'],
          sourceSite: 'local',
        ),
      );
      final service = _service(
        adapters: {'local': local},
        onlySite: 'local',
        avatarFiller: (name) async {
          started++;
          await gate.future;
          return 'https://img.example/$name.jpg';
        },
      );
      final run = service.scrape(panIdentify('SSIS-001 x.mkv'), itemKey: 'k1');
      await settle();
      expect(started, 3);
      gate.complete();
      final outcome = await run;
      expect(outcome.meta!.actressAvatars.length, 3);
    });
  });

  group('重试退避与限流整站后推', () {
    test('普通抛错重试带退避（不再立即连打）', () async {
      final slept = <Duration>[];
      var attempts = 0;
      final javdb = _SiteAdapter('javdb', (_) async {
        attempts++;
        if (attempts == 1) throw StateError('网络抖动');
        return _metaOk;
      });
      final service = _service(
        adapters: {'javdb': javdb},
        onlySite: 'javdb',
        slept: slept,
        nowMs: () => 1000000,
      );
      final outcome = await service.scrape(
        panIdentify('SSIS-001 x.mkv'),
        itemKey: 'k1',
      );
      expect(outcome.complete, isTrue);
      expect(attempts, 2);
      expect(slept, contains(const Duration(seconds: 2)));
    });

    test('撞 429：退避 5 秒且整站槽位后推，后来者一起等', () async {
      final slept = <Duration>[];
      var attempts = 0;
      final javdb = _SiteAdapter('javdb', (_) async {
        attempts++;
        if (attempts == 1) throw Exception('429 too many requests');
        return _metaOk;
      });
      final service = _service(
        adapters: {'javdb': javdb},
        onlySite: 'javdb',
        slept: slept,
        nowMs: () => 1000000,
      );
      final first = await service.scrape(
        panIdentify('SSIS-001 x.mkv'),
        itemKey: 'k1',
      );
      expect(first.complete, isTrue);
      expect(slept, contains(const Duration(seconds: 5)));
      // 整站后推：下一件的起始槽位被推到 5 秒退避＋2 秒间隔后。
      await service.scrape(
        panIdentify('SSIS-002 x.mkv'),
        itemKey: 'k2',
        force: true,
      );
      expect(slept, contains(const Duration(seconds: 7)));
    });
  });

  group('并发档位', () {
    test('默认 6 路；落盘往返；老存档无键读默认；夹取 1–12', () {
      expect(PanScrapeDefaults.settings.concurrency, 6);
      final saved = PanScrapeDefaults.settings.copyWith(concurrency: 8);
      final restored = PanScrapeSettings.fromJson(
        saved.toJson(),
        defaults: PanScrapeDefaults.settings,
      );
      expect(restored.concurrency, 8);
      final legacy = PanScrapeSettings.fromJson({
        'autoScrape': true,
        'scrapeStartVersion': 1,
      }, defaults: PanScrapeDefaults.settings);
      expect(legacy.concurrency, 6);
      expect(
        PanScrapeDefaults.settings.copyWith(concurrency: 99).concurrency,
        12,
      );
      expect(
        PanScrapeDefaults.settings.copyWith(concurrency: 0).concurrency,
        1,
      );
    });
  });

  group('发现流水线与队列并发', () {
    test('流水线：本页还没刮完，下一页已列取（旧口径等页单位）', () async {
      final rig = _Rig(
        pages: {
          'pan115|root': {
            1: (files: [_file('f1', 'SSIS-001.mkv')], hasMore: true),
            2: (files: [_file('f2', 'SSIS-002.mkv')], hasMore: false),
          },
        },
      );
      rig.queue.onLoggedInProviders({'pan115'});
      await settle();
      // 刮削被门吊住没完成，发现已翻到第 2 页。
      expect(rig.adapter.calls, greaterThan(0));
      expect(rig.listerCalls, contains('pan115|root|2'));
      rig.gate.complete();
      await settle();
      expect(rig.queue.progress.value.aggregate.scrapeDone, 2);
    });

    test('列夹 3 路并行，列取起始按 pageDelay 全局排开', () async {
      final rig = _Rig(
        pageDelay: const Duration(milliseconds: 300),
        pages: {
          'pan115|root': {
            1: (
              files: [
                _file('d1', '夹一', folder: true),
                _file('d2', '夹二', folder: true),
                _file('d3', '夹三', folder: true),
              ],
              hasMore: false,
            ),
          },
        },
        gateFolders: true,
      );
      rig.queue.onLoggedInProviders({'pan115'});
      await settle();
      // 3 个子夹同时在列（旧口径逐夹串行）。
      expect(rig.folderListStarted, ['d1', 'd2', 'd3']);
      // 起始槽位排开防 115 限流：依次等 300/600/900ms。
      expect(rig.slept, [
        const Duration(milliseconds: 300),
        const Duration(milliseconds: 600),
        const Duration(milliseconds: 900),
      ]);
      rig.folderGate.complete();
      rig.gate.complete();
      await settle();
    });

    test('运行时改并发档立即多起工人', () async {
      final rig = _Rig(concurrency: 1);
      rig.queue.onLoggedInProviders({'pan115'});
      await settle();
      rig.queue.offerFiles(
        'pan115',
        folderId: 'root',
        folderName: '',
        files: [
          _file('f1', 'SSIS-001.mkv'),
          _file('f2', 'SSIS-002.mkv'),
          _file('f3', 'SSIS-003.mkv'),
        ],
      );
      await settle();
      expect(rig.adapter.calls, 1);
      rig.queue.setConcurrency(3);
      await settle();
      expect(rig.adapter.calls, 3);
      rig.gate.complete();
      await settle();
    });
  });

  group('设置页并发档位', () {
    testWidgets('点 8 路档位落盘，选中态跟随', (tester) async {
      tester.view.physicalSize = const Size(390, 20000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: PanScrapeSettingsPage(initial: PanScrapeDefaults.settings),
        ),
      );
      await tester.pump();
      final chip = find.byKey(const ValueKey('pan-setting-concurrency-8'));
      expect(chip, findsOneWidget);
      await tester.tap(chip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(PanScrapeSettingsStore.storageKey);
      expect(raw, isNotNull);
      final json = jsonDecode(raw!) as Map<String, dynamic>;
      expect(json['concurrency'], 8);
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    });
  });
}

CloudDriveFile _file(String id, String name, {bool folder = false}) =>
    CloudDriveFile(
      id: id,
      name: name,
      isFolder: folder,
      kind: folder ? CloudFileKind.folder : CloudFileKind.video,
      sizeBytes: 500 * 1024 * 1024,
      modifiedMs: 1,
    );

class _FakeAdapter extends PanScrapeAdapter {
  _FakeAdapter(this.handler);
  final Future<PanScrapedMeta?> Function(PanScrapeContext ctx) handler;
  int calls = 0;

  @override
  PanScrapeSiteSpec get spec => const PanScrapeSiteSpec(
    id: 'fake',
    name: '假站',
    kinds: {
      PanScrapeKind.coded,
      PanScrapeKind.uncensored,
      PanScrapeKind.fc2,
      PanScrapeKind.cid,
      PanScrapeKind.film,
      PanScrapeKind.domestic,
    },
    fields: {'title', 'cover'},
    method: 'api',
  );

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) {
    calls++;
    return handler(ctx);
  }
}

/// 队列试验台：假站刮削被门吊住、假列取、内存存储。
class _Rig {
  _Rig({
    Map<String, Map<int, ({List<CloudDriveFile> files, bool hasMore})>> pages =
        const {},
    int concurrency = 6,
    Duration pageDelay = Duration.zero,
    bool gateFolders = false,
  }) {
    final d = PanScrapeDefaults.settings;
    final settings = PanScrapeSettings(
      autoScrape: true,
      adultChainEnabled: d.adultChainEnabled,
      chains: const {
        'coded': ['fake'],
        'uncensored': ['fake'],
        'fc2': ['fake'],
        'cid': ['fake'],
        'film': ['fake'],
        'domestic': ['fake'],
      },
      enabledSites: const {'fake'},
      fieldPriority: d.fieldPriority,
      siteRate: const {'fake': (minInterval: Duration.zero, maxRetries: 0)},
      successNeedsCoverAndTitle: d.successNeedsCoverAndTitle,
      preferHdCover: d.preferHdCover,
      preferVerticalPoster: d.preferVerticalPoster,
      cacheTtl: d.cacheTtl,
      negativeCacheTtl: d.negativeCacheTtl,
      maxCacheEntries: d.maxCacheEntries,
      concurrency: concurrency,
      perPageCap: d.perPageCap,
      tmdbLanguage: d.tmdbLanguage,
      javdbCookie: d.javdbCookie,
      javdbImageCdnRewrite: d.javdbImageCdnRewrite,
      enabledCategories: d.enabledCategories,
      archiveViewEnabled: d.archiveViewEnabled,
      realMoveEnabled: d.realMoveEnabled,
    );
    adapter = _FakeAdapter((_) async {
      await gate.future;
      return const PanScrapedMeta(
        title: '刮到的标题',
        cover: 'https://img.example/cover.jpg',
        code: 'SSIS-001',
        sourceSite: 'fake',
      );
    });
    queue = PanScrapeAutoQueue(
      service: PanScrapeService(
        settings: settings,
        adapters: {'fake': adapter},
        cache: PanScrapeMemoryCache(),
        sleeper: (_) async {},
      ),
      lister: (providerId, folderId, page) async {
        listerCalls.add('$providerId|$folderId|$page');
        if (gateFolders && folderId != 'root') {
          folderListStarted.add(folderId);
          await folderGate.future;
        }
        return pages['$providerId|$folderId']?[page] ??
            (files: const <CloudDriveFile>[], hasMore: false);
      },
      rootFolderIdOf: (_) => 'root',
      disposalStore: PanAdDisposalMemoryStore(),
      stateStore: PanAutoQueueMemoryStore(),
      adMover: ({required providerId, required fileId}) async => true,
      adRestorer:
          ({
            required providerId,
            required fileId,
            required targetFolderId,
          }) async => true,
      sleeper: (d) async => slept.add(d),
      nowMs: () => 1000000,
      concurrency: concurrency,
      pageDelay: pageDelay,
      pageRetryDelay: Duration.zero,
    );
  }

  late final _FakeAdapter adapter;
  late final PanScrapeAutoQueue queue;
  final gate = Completer<void>();
  final folderGate = Completer<void>();
  final listerCalls = <String>[];
  final folderListStarted = <String>[];
  final slept = <Duration>[];
}
