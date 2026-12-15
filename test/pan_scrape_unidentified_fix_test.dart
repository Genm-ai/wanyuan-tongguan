// 未识别 511 定根回归（2026-12-15 用户截图：已刮 0/0、
// 未识别 511、墙上 hhd800.com@乱码 卡）：
// 1) 番号只在父/祖父夹名、正片名是域名＋乱码尾巴时，按
//    祖先番号刮，不被广告品牌筛跳过、不判终局未识别；
// 2) 父夹本层只有子夹、正片在子夹里时，父夹向上确认刮；
// 3) 旧负缓存（按文件名判 film）不否决新识别的番号；
// 4) 未识别计数按条目最新结果，不数历史行。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/pan_scrape_adapter.dart';
import 'package:fqapp/cloud_drive/pan_scrape_ad_disposal.dart';
import 'package:fqapp/cloud_drive/pan_scrape_auto_queue.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_identify.dart';
import 'package:fqapp/cloud_drive/pan_scrape_log.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_scrape_service.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';

Future<void> settle([int turns = 120]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

CloudDriveFile file(
  String id,
  String name, {
  bool folder = false,
  int size = 2 * 1024 * 1024 * 1024,
}) => CloudDriveFile(
  id: id,
  name: name,
  isFolder: folder,
  kind: folder ? CloudFileKind.folder : CloudFileKind.video,
  sizeBytes: folder ? 0 : size,
  modifiedMs: 1,
);

class FakeAdapter extends PanScrapeAdapter {
  final codes = <String>[];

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
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    codes.add(ctx.identity.code ?? '');
    if (ctx.identity.code != 'SNOS-472') return null;
    return const PanScrapedMeta(
      title: 'SNOS-472 真标题',
      cover: 'https://img.example/cover.jpg',
      code: 'SNOS-472',
      actresses: ['某女优'],
      sourceSite: 'fake',
    );
  }
}

PanScrapeSettings testSettings() {
  final d = PanScrapeDefaults.settings;
  return PanScrapeSettings(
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
    concurrency: d.concurrency,
    perPageCap: d.perPageCap,
    tmdbLanguage: d.tmdbLanguage,
    javdbCookie: d.javdbCookie,
    javdbImageCdnRewrite: d.javdbImageCdnRewrite,
    enabledCategories: d.enabledCategories,
    archiveViewEnabled: d.archiveViewEnabled,
    realMoveEnabled: d.realMoveEnabled,
  );
}

void main() {
  test('祖先番号：由近到远认父/祖父夹番号，系统夹不认', () {
    expect(
      panAncestorCodeIdentity('hash子夹', '云下载/SNOS-472-C 标题/hash子夹')?.code,
      'SNOS-472',
    );
    expect(panAncestorCodeIdentity('云下载', '云下载'), isNull);
    expect(panAncestorCodeIdentity('', ''), isNull);
  });

  test('文件夹正片判定：番号夹内域名乱码名大文件算正片，无番号夹不算', () {
    final feature = file('f1', 'hhd800.com@498DDHP123.mp4');
    expect(
      panFolderHasPlayableVideo(
        [feature],
        folderName: 'SNOS-472-C 标题',
        folderPath: '云下载/SNOS-472-C 标题',
      ),
      isTrue,
    );
    expect(panFolderHasPlayableVideo([feature]), isFalse);
    // 小 mp4 硬信号在番号夹内照样不算正片。
    expect(
      panFolderHasPlayableVideo([
        file('f2', 'hhd800.com@498DDHP123.mp4', size: 5 * 1024 * 1024),
      ], folderName: 'SNOS-472-C 标题'),
      isFalse,
    );
  });

  test('嵌套番号夹全链：父夹向上确认、乱码正片按父夹番号刮成、不处置', () async {
    final adapter = FakeAdapter();
    final cache = PanScrapeMemoryCache();
    final service = PanScrapeService(
      settings: testSettings(),
      adapters: {'fake': adapter},
      cache: cache,
      sleeper: (_) async {},
    );
    final pages = <String, ({List<CloudDriveFile> files, bool hasMore})>{
      'root': (
        files: [file('code-folder', 'SNOS-472-C 标题', folder: true)],
        hasMore: false,
      ),
      'code-folder': (
        files: [file('hash-folder', 'a8a10cb8fa7244', folder: true)],
        hasMore: false,
      ),
      'hash-folder': (
        files: [file('feature', 'hhd800.com@498DDHP123.mp4')],
        hasMore: false,
      ),
    };
    final queue = PanScrapeAutoQueue(
      service: service,
      lister: (providerId, folderId, page) async =>
          pages[folderId] ?? (files: const <CloudDriveFile>[], hasMore: false),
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
      sleeper: (_) async {},
      pageDelay: Duration.zero,
      pageRetryDelay: Duration.zero,
    );
    await queue.restore();
    queue.onLoggedInProviders({'pan115'});
    await settle();

    final byItem = await cache.allRecords();
    // 正片文件、hash 子夹、番号父夹三条都刮到真资料。
    for (final id in ['feature', 'hash-folder', 'code-folder']) {
      final record = byItem[panAutoItemKey('pan115', id)];
      expect(record, isNotNull, reason: '$id 应有刮削记录');
      expect(record!.isNegative, isFalse, reason: '$id 不应未识别');
      expect(record.meta?.code, 'SNOS-472', reason: '$id 应按父夹番号刮');
    }
    expect(adapter.codes, contains('SNOS-472'));
    expect(queue.progress.value.aggregate.disposing, 0);
  });

  test('旧负缓存钥匙不符不否决：按文件名判 film 的旧负不挡番号链', () async {
    final adapter = FakeAdapter();
    final cache = PanScrapeMemoryCache();
    await cache.put(
      'pan115|feature',
      'film:hhd800|0|',
      null,
      fileName: 'hhd800.com@498DDHP123.mp4',
      reason: '片名在影视库查不到',
    );
    final service = PanScrapeService(
      settings: testSettings(),
      adapters: {'fake': adapter},
      cache: cache,
      sleeper: (_) async {},
    );
    final outcome = await service.scrape(
      const PanScrapeIdentity(
        kind: PanScrapeKind.coded,
        rawName: 'hhd800.com@498DDHP123.mp4',
        code: 'SNOS-472',
      ),
      itemKey: 'pan115|feature',
    );
    expect(outcome.meta?.code, 'SNOS-472');
    expect(outcome.fromCache, isFalse);
  });

  test('未识别计数按条目最新结果：重刮多次与后来刮成不重复计', () {
    String line(String result, String item) =>
        '2026-12-15T15:00:00 | result=$result | provider=pan115 | '
        'item=$item | name=x.mp4 | cache=0 | complete=0';
    final text = [
      line('unidentified', 'a'),
      line('unidentified', 'a'),
      line('identified', 'a'),
      line('unidentified', 'b'),
      line('unidentified', 'c'),
      line('partial', 'c'),
    ].join('\n');
    expect(panScrapeLogUnidentifiedCount(text), 1);
    expect(panScrapeLogUnidentifiedCount(''), 0);
  });
}
