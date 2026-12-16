// 网盘刮了没有 mp4 不能播放（2026-12-16 用户报）回归：
// 域名噪声名正片文件夹详情列集可播、目录下钻列得出、真空
// 夹如实报、存量无视频卡自愈清记录、墙上非视频存量记录
// 不挂不能播的卡。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/cloud_credential_store.dart';
import 'package:fqapp/cloud_drive/cloud_drive_client.dart';
import 'package:fqapp/cloud_drive/cloud_drive_engine.dart';
import 'package:fqapp/cloud_drive/cloud_drive_models.dart';
import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/cloud_providers.dart';
import 'package:fqapp/cloud_drive/pan_media_wall.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';

class _StubProvider extends CloudDriveProvider {
  final Map<String, List<CloudDriveFile>> folders = {};

  @override
  String get id => 'stub';
  @override
  String get displayName => '桩网盘';
  @override
  String get appName => 'stub';
  @override
  String get rootFolderId => '0';
  @override
  void Function(String, CloudCredentials)? onCredentialsRefreshed;
  @override
  void Function(String, String)? onSessionExpired;

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) =>
      throw UnimplementedError();
  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) => throw UnimplementedError();

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async => CloudFolderPage(
    files: folders[folderId] ?? const [],
    hasMore: false,
  );

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) => throw UnsupportedError('桩无搜索');

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async => CloudDirectLink(url: 'https://cdn.example/${file.id}');

  @override
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  ) => throw UnimplementedError();
  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  }) => throw UnimplementedError();
}

CloudDriveFile _file(
  String id,
  String name, {
  bool isFolder = false,
  int sizeBytes = 0,
}) => CloudDriveFile(
  id: id,
  name: name,
  isFolder: isFolder,
  kind: classifyCloudFile(name: name, isFolder: isFolder),
  sizeBytes: sizeBytes,
);

Future<CloudDriveEngine> _engine(_StubProvider provider) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = CloudCredentialStore(prefs);
  await store.save(
    'stub',
    const CloudCredentials(fields: {'cookie': 'a=b'}, savedAtMs: 1),
  );
  final dir = await Directory.systemTemp.createTemp('pan_playable_');
  return CloudDriveEngine(
    credentialStore: store,
    httpClient: http_testing.MockClient(
      (_) async => http.Response('{}', 200),
    ),
    showSuspectedAds: () => false,
    providers: {'stub': provider},
    catalogCacheDir: () async => dir,
  );
}

class _EmptyFolderGateway extends CloudCatalogGateway {
  @override
  Future<CatalogPage> catalog({
    required String source,
    required int page,
    required String query,
    required String category,
  }) => throw UnimplementedError();

  @override
  Future<DramaDetail> detail(Drama drama) async =>
      DramaDetail(drama, const [], warning: '文件夹里没有视频');

  @override
  Future<PlaybackPlan> resolve(Drama drama, Episode episode) =>
      throw UnimplementedError();
}

void main() {
  test('刮削文件夹记录墙上判文件夹，老记录无 isFolder 也判', () {
    final data = buildPanMediaWall(
      records: {
        'pan115|pan115:folder1': const PanScrapeCacheRecord(
          atMs: 2,
          identityKey: 'code:SONE-337',
          fileName: 'SONE-337',
          meta: PanScrapedMeta(title: 'SONE-337', cover: 'https://x/c.jpg'),
        ),
        'pan115|pan115:file1': const PanScrapeCacheRecord(
          atMs: 1,
          identityKey: 'code:ABC-123',
          fileName: 'ABC-123.mp4',
          sizeBytes: 100000000,
          meta: PanScrapedMeta(title: 'ABC-123', cover: 'https://x/d.jpg'),
        ),
      },
      providerScope: {'pan115'},
    );
    final entries = [
      ...data.hero,
      ...data.recent,
      for (final g in data.groups) ...g.entries,
    ];
    final folder = entries.firstWhere((e) => e.itemId.contains('folder1'));
    final file = entries.firstWhere((e) => e.itemId.contains('file1'));
    expect(folder.isFolder, isTrue);
    expect(file.isFolder, isFalse);
  });

  test('isFolder 落盘往返', () {
    const r = PanScrapeCacheRecord(
      atMs: 1,
      identityKey: 'code:X-1',
      isFolder: true,
    );
    expect(PanScrapeCacheRecord.fromJson(r.toJson()).isFolder, isTrue);
  });

  test('墙上非视频存量记录：字幕/zip 不挂卡，mp3/jpg 进其他组', () {
    PanScrapeCacheRecord rec(String code, String name) =>
        PanScrapeCacheRecord(
          atMs: 1,
          identityKey: 'code:$code',
          fileName: name,
          meta: PanScrapedMeta(title: code, cover: 'https://x/c.jpg'),
        );
    final data = buildPanMediaWall(
      records: {
        'pan115|pan115:s1': rec('SNOS-472', 'SNOS-472.srt'),
        'pan115|pan115:z1': rec('SNOS-473', 'SNOS-473.zip'),
        'pan115|pan115:a1': rec('SNOS-474', 'SNOS-474.mp3'),
        'pan115|pan115:i1': rec('SNOS-475', 'SNOS-475.jpg'),
      },
      providerScope: {'pan115'},
    );
    final entries = [
      ...data.hero,
      ...data.recent,
      for (final g in data.groups) ...g.entries,
    ];
    final ids = entries.map((e) => e.itemId).toList();
    expect(ids.any((id) => id.contains('s1')), isFalse);
    expect(ids.any((id) => id.contains('z1')), isFalse);
    expect(ids.any((id) => id.contains('a1')), isTrue);
    expect(ids.any((id) => id.contains('i1')), isTrue);
  });

  test('夹内只有域名噪声名正片：详情列集可播、目录下钻列得出', () async {
    final provider = _StubProvider()
      ..folders['fold1'] = [
        _file(
          'v1',
          'hhd800.com@498DDHP123.mp4',
          sizeBytes: 2 * 1024 * 1024 * 1024,
        ),
        _file('ad1', '4mm.pw.mp4', sizeBytes: 5 * 1024 * 1024),
        _file('c1', 'cover.jpg'),
      ];
    final engine = await _engine(provider);
    engine.seedFileEntry(
      'stub',
      _file('fold1', 'SNOS-472', isFolder: true),
    );
    const drama = Drama(id: 'stub:fold1', source: 'cloud:stub', title: 'SNOS-472');
    final detail = await engine.detail(drama);
    expect(detail.episodes.map((e) => e.id).toList(), ['v1']);
    final plan = await engine.resolve(drama, detail.episodes.first);
    expect(plan.url, 'https://cdn.example/v1');

    final page = await engine.catalog(
      source: 'cloud:stub',
      page: 1,
      query: '',
      category: 'fold1',
    );
    expect(page.items.map((d) => d.id), contains('stub:v1'));
    expect(page.items.map((d) => d.id), isNot(contains('stub:ad1')));
  });

  test('真空夹（只有封面图）：如实报文件夹里没有视频', () async {
    final provider = _StubProvider()
      ..folders['fold2'] = [_file('c1', 'cover.jpg')];
    final engine = await _engine(provider);
    engine.seedFileEntry(
      'stub',
      _file('fold2', 'SNOS-472', isFolder: true),
    );
    final detail = await engine.detail(
      const Drama(id: 'stub:fold2', source: 'cloud:stub', title: 'SNOS-472'),
    );
    expect(detail.episodes, isEmpty);
    expect(detail.warning, '文件夹里没有视频');
  });

  test('存量无视频卡自愈：清记录、离线落点给文件夹本身', () async {
    SharedPreferences.setMockInitialValues({});
    final cache = PanScrapePrefsCache.shared();
    const itemKey = 'stub|stub:fold9';
    await cache.put(
      itemKey,
      'code:SNOS-472',
      const PanScrapedMeta(title: 'SNOS-472', cover: 'https://x/c.jpg'),
      fileName: 'SNOS-472',
      isFolder: true,
    );
    await cache.markLocation(itemKey, 'parent1', '女优/SNOS-472父夹');

    final client = CloudDriveContentClient(
      providerId: 'stub',
      gateway: _EmptyFolderGateway(),
    );
    final detail = await client.detail('stub:fold9');
    expect(detail.episodes, isEmpty);
    expect(detail.extra['folder_id'], 'fold9');
    expect(detail.extra['folder_path'], '女优/SNOS-472父夹/SNOS-472');
    expect(detail.synopsis, contains('已从刮削库移除'));
    expect(await cache.byItem(itemKey), isNull);
  });
}
