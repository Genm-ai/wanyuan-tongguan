import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';
import 'package:fqapp/cloud_drive/pan_scrape_tg_notify.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  PanScrapeNotifyItem item(String key, {String title = '片'}) =>
      PanScrapeNotifyItem(
        itemKey: key,
        title: title,
        code: 'ABC-123',
        actresses: const ['女优甲'],
        panName: '115网盘',
      );

  test('攒批合并一条发，已报记账不重复', () async {
    final batches = <List<PanScrapeNotifyItem>>[];
    final notify = PanScrapeTgNotify(
      sender: (items) async {
        batches.add(items);
        return true;
      },
      window: const Duration(hours: 1),
    );
    await notify.offer(item('pan115|1'));
    await notify.offer(item('pan115|2'));
    await notify.offer(item('pan115|1')); // 攒批内重复丢
    expect(batches, isEmpty);
    await notify.flush();
    expect(batches.length, 1);
    expect(batches.single.length, 2);

    // 已报过的不再报。
    await notify.offer(item('pan115|1'));
    await notify.flush();
    expect(batches.length, 1);
  });

  test('攒满一批立即发', () async {
    final batches = <List<PanScrapeNotifyItem>>[];
    final notify = PanScrapeTgNotify(
      sender: (items) async {
        batches.add(items);
        return true;
      },
      window: const Duration(hours: 1),
      maxBatch: 2,
    );
    await notify.offer(item('a|1'));
    await notify.offer(item('a|2'));
    expect(batches.length, 1);
    expect(batches.single.length, 2);
  });

  test('发送失败不记账，下次可再报', () async {
    var ok = false;
    final batches = <List<PanScrapeNotifyItem>>[];
    final notify = PanScrapeTgNotify(
      sender: (items) async {
        batches.add(items);
        return ok;
      },
      window: const Duration(hours: 1),
    );
    await notify.offer(item('a|1'));
    await notify.flush();
    ok = true;
    await notify.offer(item('a|1'));
    await notify.flush();
    expect(batches.length, 2);
  });

  test('设置开关默认开，存档往返', () {
    expect(PanScrapeDefaults.settings.tgNotifyGroup, isTrue);
    final off = PanScrapeDefaults.settings.copyWith(tgNotifyGroup: false);
    final back = PanScrapeSettings.fromJson(
      off.toJson(),
      defaults: PanScrapeDefaults.settings,
    );
    expect(back.tgNotifyGroup, isFalse);
    // 老存档缺键按默认开。
    final legacy = PanScrapeSettings.fromJson(
      const {},
      defaults: PanScrapeDefaults.settings,
    );
    expect(legacy.tgNotifyGroup, isTrue);
  });

  test('网盘名显具体网盘', () {
    expect(panNotifyPanName('pan115'), '115网盘');
    expect(panNotifyPanName('pikpak'), 'PikPak网盘');
    expect(panNotifyPanName('unknown'), '网盘');
  });
}
