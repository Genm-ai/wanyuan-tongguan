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
  test('不可用网关全链静默，手动检查明说不支持', () async {
    final service = HotUpdateService();
    await service.checkAutomatically();
    expect(service.state.value.phase, HotUpdatePhase.unavailable);
    final state = await service.checkManually();
    expect(state.phase, HotUpdatePhase.unavailable);
    expect(state.message, contains('不支持热更新'));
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
    expect(HotUpdateService.versionLabel('2026.12.134', 3), '2026.12.134·补丁3');
  });

  HotPatchEntry entry({
    String flavor = 'auth',
    int base = 202612133,
    int patch = 1,
    String flutter = '3.50.0',
  }) => HotPatchEntry(
    flavor: flavor,
    baseVersionCode: base,
    patch: patch,
    flutterVersion: flutter,
    urls: const ['https://example.invalid/libapp.so'],
    sha256: 'a' * 64,
    size: 1024,
  );

  test('清单条目解析：镜像并入下载地址，坏条目丢弃', () {
    final parsed = HotPatchEntry.fromJson(<String, Object?>{
      'flavor': 'auth',
      'baseVersionCode': 202612133,
      'patch': 2,
      'flutter': '3.50.0',
      'url': 'https://github.com/x/libapp.so',
      'mirrors': ['https://gh-proxy.com/https://github.com/x/libapp.so'],
      'sha256': 'A' * 64,
      'size': 2048,
    });
    expect(parsed, isNotNull);
    expect(parsed!.urls.length, 2);
    expect(parsed.sha256, 'a' * 64);
    expect(HotPatchEntry.fromJson(<String, Object?>{'patch': 1}), isNull);
    expect(HotPatchEntry.fromJson('junk'), isNull);
  });

  test('挑补丁：flavor/基线/Flutter 版本全对上才下，取最新号', () {
    final entries = [
      entry(patch: 1),
      entry(patch: 3),
      entry(patch: 9, flavor: 'test'),
      entry(patch: 8, base: 202612132),
      entry(patch: 7, flutter: '3.44.0'),
    ];
    final picked = selectHotPatch(
      entries,
      flavor: 'auth',
      baseVersionCode: 202612133,
      flutterVersion: '3.50.0',
      installedPatch: 0,
      blacklist: const {},
    );
    expect(picked?.patch, 3);
  });

  test('挑补丁：已装更新或黑名单里的不重复下', () {
    final entries = [entry(patch: 2), entry(patch: 3)];
    expect(
      selectHotPatch(
        entries,
        flavor: 'auth',
        baseVersionCode: 202612133,
        flutterVersion: '3.50.0',
        installedPatch: 3,
        blacklist: const {},
      ),
      isNull,
    );
    expect(
      selectHotPatch(
        entries,
        flavor: 'auth',
        baseVersionCode: 202612133,
        flutterVersion: '3.50.0',
        installedPatch: 0,
        blacklist: const {3},
      )?.patch,
      2,
    );
  });

  test('ELF 闸：arm64 头过，错包/半截挡', () {
    final head = List<int>.filled(20, 0);
    head[0] = 0x7F;
    head[1] = 0x45;
    head[2] = 0x4C;
    head[3] = 0x46;
    head[4] = 2;
    head[5] = 1;
    head[18] = 183;
    expect(isArm64ElfHead(head), isTrue);
    head[18] = 62; // x86_64
    expect(isArm64ElfHead(head), isFalse);
    expect(isArm64ElfHead(head.sublist(0, 10)), isFalse);
  });
}
