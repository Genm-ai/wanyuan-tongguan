import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/hot_update.dart';

class _FakeGateway implements HotUpdateGateway {
  _FakeGateway({this.update = false, this.fail = false});

  bool available = true;
  bool update;
  bool fail;
  int checks = 0;
  int downloads = 0;

  @override
  bool get isAvailable => available;
  @override
  Future<int?> currentPatch() async => 2;
  @override
  Future<bool> hasUpdate() async {
    checks++;
    if (fail) throw StateError('offline');
    return update;
  }

  @override
  Future<void> download() async => downloads++;
  @override
  Future<int?> nextPatch() async => update ? 3 : 2;
}

void main() {
  test('不可用网关全链静默，手动检查明说未带更新器', () async {
    final service = HotUpdateService();
    await service.checkAutomatically();
    expect(service.state.value.phase, HotUpdatePhase.unavailable);
    final state = await service.checkManually();
    expect(state.phase, HotUpdatePhase.unavailable);
    expect(state.message, contains('未带热更新器'));
  });

  test('有补丁下载落盘进待重启，补丁号齐', () async {
    final gateway = _FakeGateway(update: true);
    final service = HotUpdateService(gateway: gateway);
    await service.checkAutomatically();
    expect(service.state.value.phase, HotUpdatePhase.restartRequired);
    expect(service.state.value.currentPatch, 2);
    expect(service.state.value.nextPatch, 3);
    expect(gateway.downloads, 1);
  });

  test('无补丁报已是最新不下载', () async {
    final gateway = _FakeGateway();
    final service = HotUpdateService(gateway: gateway);
    final state = await service.checkManually();
    expect(state.phase, HotUpdatePhase.upToDate);
    expect(gateway.downloads, 0);
  });

  test('检查失败不抛错，下轮可再试', () async {
    final gateway = _FakeGateway(fail: true);
    final service = HotUpdateService(gateway: gateway);
    await service.checkAutomatically();
    expect(service.state.value.phase, HotUpdatePhase.failed);
    gateway.fail = false;
    final state = await service.checkManually();
    expect(state.phase, HotUpdatePhase.upToDate);
  });

  test('自动检查 6 小时节流，手动不受节流', () async {
    final gateway = _FakeGateway();
    var now = DateTime(2026, 12, 15, 12);
    final service = HotUpdateService(gateway: gateway, now: () => now);
    await service.checkAutomatically();
    await service.checkAutomatically();
    expect(gateway.checks, 1);
    now = now.add(const Duration(hours: 6));
    await service.checkAutomatically();
    expect(gateway.checks, 2);
    await service.checkManually();
    expect(gateway.checks, 3);
  });

  test('版本展示带补丁号', () {
    expect(HotUpdateService.versionLabel('2026.12.134', null), '2026.12.134');
    expect(
      HotUpdateService.versionLabel('2026.12.134', 3),
      '2026.12.134·补丁3',
    );
  });
}
