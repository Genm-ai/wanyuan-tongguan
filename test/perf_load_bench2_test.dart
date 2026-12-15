// 加载性能测量夹具二（2026-12-05）：把 load() 冷启各路径拆开定版。
//
// bench1 的 L2/L3 数字被「索引缓存未落盘的竞态」污染，本组单
// test 串行走完：装好→等索引真落盘→逐路径测，每步显式等待、
// 无后台任务并发污染。跑法同 bench1，看 [BENCH] 行。
import 'dart:convert';
import 'dart:io';

import 'support/stripped_site_library.dart';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/live_sources.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:fqapp/services/sql_text_stream.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'perf_load_bench_test.dart'
    as bench1
    show SqliteLib, FfiSiteLibraryExecutor;

void bench(String name, int ms, [String extra = '']) {
  // ignore: avoid_print
  print('[BENCH] $name = ${ms}ms $extra');
}

Future<T> timed<T>(String name, Future<T> Function() run) async {
  final sw = Stopwatch()..start();
  final result = await run();
  sw.stop();
  bench(name, sw.elapsedMilliseconds);
  return result;
}

Future<void> waitForFile(
  File file, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final sw = Stopwatch()..start();
  while (!await file.exists()) {
    if (sw.elapsed > timeout) throw StateError('等文件超时：${file.path}');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  // 等写完落定（写方是 writeAsString+rename，出现即完整；仍留一点余量）。
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

void main() {
  // 站点库已剥离到插件市场：没有随包资产时整组跳过（见
  // test/support/stripped_site_library.dart）。
  if (!hasBundledSiteLibrary) {
    test('站点库已剥离到插件市场', () {}, skip: strippedLibrarySkipReason);
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();

  final sqlite = bench1.SqliteLib.tryLoad();
  if (sqlite == null) {
    test('libsqlite3 不在，本组跳过', () {}, skip: '主机无 libsqlite3');
    return;
  }

  late Uint8List assetBytes;
  late String assetSha;

  Future<SiteLibrarySqlExecutor> realFactory(String path) =>
      bench1.FfiSiteLibraryExecutor.open(sqlite, path);

  SiteLibraryService makeService(Directory root) {
    return SiteLibraryService(
      supportDirectoryProvider: () async => root,
      readExecutorFactory: realFactory,
      importer: SiteLibraryImporter(executorFactory: realFactory),
      assetLoader: (_) async =>
          File('assets/site_library/roster.json').readAsString(),
      assetBytesLoader: (_) async =>
          ByteData.view(Uint8List.fromList(assetBytes).buffer),
    );
  }

  SiteLibraryService makeDirectService(Directory root) {
    return SiteLibraryService(
      supportDirectoryProvider: () async => root,
      readExecutorFactory: realFactory,
      importer: SiteLibraryImporter(
        executorFactory: (_) async => throw StateError('夹具：装库链必败'),
      ),
      assetLoader: (_) async =>
          File('assets/site_library/roster.json').readAsString(),
      assetBytesLoader: (_) async =>
          ByteData.view(Uint8List.fromList(assetBytes).buffer),
    );
  }

  setUpAll(() async {
    assetBytes = await File(bundledSiteLibraryAssetPath).readAsBytes();
    assetSha = sha256.convert(assetBytes).toString();
  });

  test('冷启各路径定版', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('perf_paths_');
    addTearDown(() {
      LiveSources.sqlSources = [];
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final libDir = Directory('${root.path}/site_library');
    final dbFile = File('${libDir.path}/site_library.db');
    final indexFile = File('${libDir.path}/stations_index_db.json');

    // 装好（不计时），等 DB 索引缓存真落盘。
    final installer = makeService(root);
    await installer.ensureBundledSiteLibraryLoaded();
    expect(installer.imported, isTrue);
    expect(installer.stations, hasLength(639));
    await waitForFile(indexFile);
    bench(
      'P0 落盘库大小',
      0,
      '${await dbFile.length()} bytes；索引 ${await indexFile.length()} bytes',
    );
    LiveSources.sqlSources = [];

    // 流式 sha 两遍（无并发污染）。
    for (var i = 1; i <= 2; i++) {
      await timed('P1 流式 sha256(DB) 第 $i 遍', () async {
        final digest = await sha256.bind(dbFile.openRead()).first;
        return digest.toString();
      });
    }

    // C1：冷 load()（索引复用路径）×3。
    for (var i = 1; i <= 3; i++) {
      final cold = makeService(root);
      await timed('P2 冷 load() 索引复用 第 $i 次', () => cold.load());
      expect(cold.imported, isTrue);
      expect(cold.stations, hasLength(639));
    }

    // C2：删索引 → 冷 load() 全量读 ×2（每次读完等索引重写落盘）。
    for (var i = 1; i <= 2; i++) {
      await indexFile.delete();
      final cold = makeService(root);
      await timed('P3 冷 load() 全量读（无索引）第 $i 次', () => cold.load());
      expect(cold.imported, isTrue);
      expect(cold.stations, hasLength(639));
      await waitForFile(indexFile);
    }

    // C3：冷 ensure 全程（资产 sha＋load 索引复用）×2。
    for (var i = 1; i <= 2; i++) {
      final cold = makeService(root);
      await timed(
        'P4 冷 ensure 全程 第 $i 次',
        () => cold.ensureBundledSiteLibraryLoaded(),
      );
      expect(cold.imported, isTrue);
      expect(cold.stations, hasLength(639));
    }

    // 切行单程（parse 的上半段成本）。
    final lineStats = await timed('P5 gzip+sqlTextLines 单程', () async {
      var lines = 0;
      var chars = 0;
      await for (final line in sqlTextLines(
        Stream<List<int>>.value(assetBytes).transform(gzip.decoder),
      )) {
        lines++;
        chars += line.length;
      }
      return (lines, chars);
    });
    bench('P5 行数/字数', 0, '${lineStats.$1} 行 ${lineStats.$2} 字符');
  }, timeout: const Timeout(Duration(minutes: 15)));

  test('直读 materialize 变体', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('perf_direct_');
    addTearDown(() {
      LiveSources.sqlSources = [];
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final libDir = Directory('${root.path}/site_library');
    final stationCache = File('${libDir.path}/stations_index.json');

    final first = makeDirectService(root);
    await first.ensureBundledSiteLibraryLoaded();
    expect(first.imported, isTrue);
    await waitForFile(stationCache);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('site_library_bundled_direct_sha256_v1'), assetSha);

    // D2：删站表缓存、代码文件都在 → parse+validate+materialize(只查在不在)。
    await stationCache.delete();
    final d2 = makeDirectService(root);
    await timed('P6 直读重装（代码已在盘）', () => d2.ensureBundledSiteLibraryLoaded());
    expect(d2.imported, isTrue);
    expect(d2.stations, hasLength(639));
    await waitForFile(stationCache);

    // D3：再删代码目录 → materialize 全量写盘。
    await stationCache.delete();
    final codeDir = Directory('${libDir.path}/code');
    if (await codeDir.exists()) await codeDir.delete(recursive: true);
    final d3 = makeDirectService(root);
    await timed('P7 直读重装（代码全量写盘）', () => d3.ensureBundledSiteLibraryLoaded());
    expect(d3.imported, isTrue);
    expect(d3.stations, hasLength(639));

    // D4：冷启站表缓存路径 ×2（基线复测，与 bench1 L5 对照）。
    for (var i = 1; i <= 2; i++) {
      final cold = makeDirectService(root);
      await timed(
        'P8 直读冷启（站表缓存）第 $i 次',
        () => cold.ensureBundledSiteLibraryLoaded(),
      );
      expect(cold.imported, isTrue);
      expect(cold.stations, hasLength(639));
    }
    // JSON 往返微观：站表缓存解码。
    final cacheText = await stationCache.readAsString();
    await timed(
      'P9 站表缓存 JSON 解码（${cacheText.length} 字符）',
      () async => jsonDecode(cacheText),
    );
  }, timeout: const Timeout(Duration(minutes: 15)));
}
