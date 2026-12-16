// 文件夹刮削闸（2026-12-15 用户令：没有视频一个文件夹名
// 就刮太草率）：只有夹内有可播正片才算，广告片/图片不算。
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/pan_scrape_auto_queue.dart';

CloudDriveFile _file(
  String name, {
  bool isFolder = false,
  int sizeBytes = 0,
  int? durationSeconds,
}) => CloudDriveFile(
  id: name,
  name: name,
  isFolder: isFolder,
  kind: classifyCloudFile(name: name, isFolder: isFolder),
  sizeBytes: sizeBytes,
  durationSeconds: durationSeconds,
);

void main() {
  group('panFolderHasPlayableVideo', () {
    test('空夹/只有图片字幕：不算有正片', () {
      expect(panFolderHasPlayableVideo(const []), isFalse);
      expect(
        panFolderHasPlayableVideo([
          _file('cover.jpg'),
          _file('JUR-374.srt'),
          _file('说明.txt'),
        ]),
        isFalse,
      );
    });

    test('只有广告小 mp4：不算有正片', () {
      expect(
        panFolderHasPlayableVideo([
          _file('4mm.pw.mp4', sizeBytes: 5 * 1024 * 1024),
        ]),
        isFalse,
      );
    });

    test('有正片视频：算', () {
      expect(
        panFolderHasPlayableVideo([
          _file('cover.jpg'),
          _file('JUR-374.mp4', sizeBytes: 2 * 1024 * 1024 * 1024),
        ]),
        isTrue,
      );
    });

    test('只有子文件夹：本夹不算（子夹自己确认）', () {
      expect(
        panFolderHasPlayableVideo([_file('JUR-374', isFolder: true)]),
        isFalse,
      );
    });

    // 2026-12-16 网盘刮了没有 mp4 不能播放：刮削闸与详情/
    // 目录共用 panIsPlayableVideoFile，闸认的正片详情也认。
    test('域名噪声名正片：严格档不算、番号夹档算，闸口径一致', () {
      final noise = _file(
        'hhd800.com@498DDHP123.mp4',
        sizeBytes: 2 * 1024 * 1024 * 1024,
      );
      expect(panIsPlayableVideoFile(noise), isFalse);
      expect(panIsPlayableVideoFile(noise, codeAncestor: true), isTrue);
      expect(
        panFolderHasPlayableVideo([noise], folderName: 'SNOS-472'),
        isTrue,
      );
      expect(panFolderHasPlayableVideo([noise]), isFalse);
    });

    test('硬广告两档都不算：广告关键词/小 mp4/非视频', () {
      final keyword = _file(
        '棋牌推广.mp4',
        sizeBytes: 2 * 1024 * 1024 * 1024,
      );
      final small = _file('SNOS-472.mp4', sizeBytes: 5 * 1024 * 1024);
      final image = _file('SNOS-472.jpg');
      for (final f in [keyword, small, image]) {
        expect(panIsPlayableVideoFile(f), isFalse, reason: f.name);
        expect(
          panIsPlayableVideoFile(f, codeAncestor: true),
          isFalse,
          reason: f.name,
        );
      }
    });

    test('mts 等扩展名认视频正片', () {
      final mts = _file('SNOS-472.mts', sizeBytes: 2 * 1024 * 1024 * 1024);
      expect(mts.kind, CloudFileKind.video);
      expect(panIsPlayableVideoFile(mts), isTrue);
    });
  });
}
