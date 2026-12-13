import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/cloud_drive/cloud_drive_client.dart';
import 'package:fqapp/cloud_drive/cloud_drive_models.dart';
import 'package:fqapp/cloud_drive/cloud_drive_types.dart';

class _Gateway implements CloudCatalogGateway {
  @override
  Future<CatalogPage> catalog({
    required String source,
    required int page,
    required String query,
    required String category,
  }) async => CatalogPage(const [], hasMore: false, page: page);

  @override
  Future<DramaDetail> detail(Drama drama) async =>
      DramaDetail(drama, [Episode({'id': 'f1', 'title': 'HEYZO-2821.mp4'}, 1)]);

  @override
  Future<PlaybackPlan> resolve(Drama drama, Episode episode) async =>
      const PlaybackPlan(url: 'https://cdn.example/a.mp4');

  @override
  Future<bool> seedFileEntry({
    required String providerId,
    required CloudDriveFile file,
  }) async => false;
}

void main() {
  test('网盘详情线路显具体网盘，不落「在线播放」', () async {
    for (final (id, name) in [
      ('pan115', '115网盘'),
      ('pikpak', 'PikPak网盘'),
      ('guangya', '光鸭云盘'),
      ('telegram', 'TG网盘'),
    ]) {
      final client = CloudDriveContentClient(
        providerId: id,
        gateway: _Gateway(),
      );
      final detail = await client.detail('$id:f1');
      expect(detail.extra['vod_play_from'], name);
      expect(detail.extra['source'], name);
    }
  });
}
