import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/cloud_drive/pan_media_wall.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';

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
}
