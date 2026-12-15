import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/app_update.dart';
import 'package:fqapp/services/playback_format.dart';
import 'package:fqapp/services/player_preferences.dart';
import 'package:fqapp/widgets/player/playlet_danmaku_settings.dart';

/// 糖果功能对照批：咱们缺的四件自研补齐（弹幕屏蔽词、自定义倍速
/// 0.01 微调、更新弹窗包大小+发布时间、清缓存报释放量见页面接线）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('弹幕屏蔽词', () {
    test('命中不分大小写、开关关不生效、空表不误伤', () {
      const settings = DanmakuSettings(blockWords: ['剧透', 'AD']);
      expect(settings.isBlocked('前面剧透预警'), isTrue);
      expect(settings.isBlocked('this is ad'), isTrue);
      expect(settings.isBlocked('好看'), isFalse);
      expect(
        const DanmakuSettings(
          blockEnabled: false,
          blockWords: ['剧透'],
        ).isBlocked('剧透'),
        isFalse,
      );
      expect(const DanmakuSettings().isBlocked('剧透'), isFalse);
    });

    test('归一去空白去重截长封顶', () {
      final words = DanmakuSettings.normalizeBlockWords([
        ' 剧透 ',
        '剧透',
        '',
        'AD',
        'ad',
      ]);
      expect(words, ['剧透', 'AD']);
    });

    test('落盘往返、老存档无键回默认开+空表', () async {
      SharedPreferences.setMockInitialValues({});
      final fresh = await DanmakuSettings.load();
      expect(fresh.blockEnabled, isTrue);
      expect(fresh.blockWords, isEmpty);
      await DanmakuSettings.save(
        const DanmakuSettings(blockEnabled: false, blockWords: ['剧透']),
      );
      final loaded = await DanmakuSettings.load();
      expect(loaded.blockEnabled, isFalse);
      expect(loaded.blockWords, ['剧透']);
    });
  });

  group('自定义倍速', () {
    test('0.01 微调不吸附档位、钳 0.5..3、百分位取整', () {
      expect(normalizePlaybackRate(1.03), 1.03);
      expect(normalizePlaybackRate(1.034), 1.03);
      expect(normalizePlaybackRate(0.1), 0.5);
      expect(normalizePlaybackRate(9), 3);
      expect(normalizePlaybackRate(double.nan), 1);
      expect(normalizePlaybackRate(1.25), 1.25);
    });

    test('文案不带浮点尾巴', () {
      expect(formatPlaybackRate(1), '1');
      expect(formatPlaybackRate(1.03), '1.03');
      expect(formatPlaybackRate(1.5), '1.5');
      expect(formatPlaybackRate(0.75), '0.75');
    });

    test('自定义倍速落盘往返保持', () async {
      SharedPreferences.setMockInitialValues({});
      await PlayerPreferences.savePlaybackRate(1.03);
      expect(await PlayerPreferences.loadPlaybackRate(), 1.03);
    });
  });

  group('更新弹窗包大小与发布时间', () {
    test('published_at 解析、大小格式化、缺项整行隐藏', () {
      final info = selectAppRelease(<dynamic>[
        {
          'tag_name': 'v2026.12.136',
          'name': '鸿蒙视界 v2026.12.136',
          'body': '说明',
          'html_url': 'https://example.com/r',
          'published_at': '2026-12-15T12:00:00Z',
          'assets': [
            {
              'name': 'hmfq-arm64.apk',
              'browser_download_url': 'https://example.com/a.apk',
              'size': 89687231,
            },
          ],
        },
      ])!;
      expect(info.publishedAt, isNotNull);
      expect(formatApkSize(89687231), '85.5 MB');
      final line = appUpdateMetaLine(info)!;
      expect(line, contains('安装包 85.5 MB'));
      expect(line, contains('发布于 2026-12-15'));
      expect(
        appUpdateMetaLine(
          AppReleaseInfo(
            version: info.version,
            tag: info.tag,
            name: info.name,
            notes: '',
            htmlUrl: '',
          ),
        ),
        isNull,
      );
    });
  });
}
