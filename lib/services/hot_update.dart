// 热更新（2026-12-15 用户令「更新修改热更新」）：不用重装、
// 重启软件即生效。走 Shorebird Code Push：先发一版带更新器的
// 基线包覆盖装一次，此后 lib/ 的 Dart 修复打补丁后台下载，
// 重启进程生效；原生/assets/权限变更仍须发整包基线。
//
// 本文件是壳侧全链：启动/回前台自动检查、下载、弹「已更新
// 重启生效」、走现成 fqapp/core_restart 换进程重启、补丁号
// 展示。底层补丁通道收在 HotUpdateGateway 一处，已接官方包
// shorebird_code_push 的 ShorebirdUpdater（ShorebirdHotUpdate
// Gateway）。基线包不是 shorebird release 构建时更新器不可用，
// 全链静默不挡启动、不弹任何东西；基线包里真查真下。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import 'app_log.dart';

enum HotUpdatePhase {
  /// 本包不带更新器（普通构建/未接 Shorebird 基线）：静默。
  unavailable,

  /// 已是最新（或还没查过）。
  upToDate,

  /// 正在检查/下载补丁。
  checking,

  /// 补丁已下载落盘，重启进程即生效。
  restartRequired,

  /// 本轮检查/下载失败，下轮自动再试，不打扰用户。
  failed,
}

class HotUpdateState {
  const HotUpdateState({
    this.phase = HotUpdatePhase.unavailable,
    this.currentPatch,
    this.nextPatch,
    this.message = '',
  });

  final HotUpdatePhase phase;

  /// 当前正在跑的补丁号，null=基线原码。
  final int? currentPatch;

  /// 已下载、下次启动生效的补丁号。
  final int? nextPatch;
  final String message;

  HotUpdateState copyWith({
    HotUpdatePhase? phase,
    int? currentPatch,
    int? nextPatch,
    String? message,
  }) {
    return HotUpdateState(
      phase: phase ?? this.phase,
      currentPatch: currentPatch ?? this.currentPatch,
      nextPatch: nextPatch ?? this.nextPatch,
      message: message ?? this.message,
    );
  }
}

/// 补丁通道网关。接 shorebird_code_push 时实现本接口：
/// isAvailable→ShorebirdUpdater().isAvailable，
/// currentPatch→readCurrentPatch()?.number，
/// hasUpdate→checkForUpdate()==UpdateStatus.outdated，
/// download→update()，nextPatch→readNextPatch()?.number。
abstract interface class HotUpdateGateway {
  bool get isAvailable;
  Future<int?> currentPatch();
  Future<bool> hasUpdate();
  Future<void> download();
  Future<int?> nextPatch();
}

/// 未接基线时的网关：恒不可用，全链静默。
class UnavailableHotUpdateGateway implements HotUpdateGateway {
  const UnavailableHotUpdateGateway();

  @override
  bool get isAvailable => false;
  @override
  Future<int?> currentPatch() async => null;
  @override
  Future<bool> hasUpdate() async => false;
  @override
  Future<void> download() async {}
  @override
  Future<int?> nextPatch() async => null;
}

/// Shorebird 官方网关（2026-12-15 接通）：普通 flutter build
/// 包里 isAvailable=false 全链静默，shorebird release 基线包
/// 里才真查真下补丁。shorebird.yaml 设 auto_update:false，
/// 检查/下载全走本服务（启动+回前台+手动），下完弹重启确认。
class ShorebirdHotUpdateGateway implements HotUpdateGateway {
  ShorebirdHotUpdateGateway([ShorebirdUpdater? updater])
    : _updater = updater ?? ShorebirdUpdater();

  final ShorebirdUpdater _updater;

  /// 最近一次 checkForUpdate 的状态：download 据此决定真下
  /// （outdated）还是已落盘只等重启（restartRequired，含
  /// 回滚已摘补丁），不重复打网络。
  UpdateStatus? _lastStatus;

  @override
  bool get isAvailable => _updater.isAvailable;

  @override
  Future<int?> currentPatch() async =>
      (await _updater.readCurrentPatch())?.number;

  @override
  Future<bool> hasUpdate() async {
    _lastStatus = await _updater.checkForUpdate();
    return _lastStatus == UpdateStatus.outdated ||
        _lastStatus == UpdateStatus.restartRequired;
  }

  @override
  Future<void> download() async {
    if (_lastStatus == UpdateStatus.restartRequired) return;
    await _updater.update();
  }

  @override
  Future<int?> nextPatch() async => (await _updater.readNextPatch())?.number;
}

class HotUpdateService {
  HotUpdateService({HotUpdateGateway? gateway, DateTime Function()? now})
    : _gateway = gateway ?? ShorebirdHotUpdateGateway(),
      _now = now ?? DateTime.now;

  static final HotUpdateService instance = HotUpdateService();

  /// 自动检查节流：启动查一次，回前台距上次满 6 小时才再查，
  /// 补丁检查走网络不许每次切回都打。手动检查不受节流。
  static const autoCheckInterval = Duration(hours: 6);

  static const _restartChannel = MethodChannel('fqapp/core_restart');

  final HotUpdateGateway _gateway;
  final DateTime Function() _now;
  final ValueNotifier<HotUpdateState> state = ValueNotifier(
    const HotUpdateState(),
  );

  Future<void>? _inFlight;
  DateTime? _lastAutoCheck;
  bool _restartPromptShown = false;

  bool get isAvailable => _gateway.isAvailable;

  /// 版本展示口径：基线版号 + 补丁号，如 2026.12.134·补丁3。
  static String versionLabel(String baseVersion, int? patch) =>
      patch == null ? baseVersion : '$baseVersion·补丁$patch';

  /// 启动/回前台自动检查：不可用或未到节流点直接返回。
  Future<void> checkAutomatically() {
    if (!_gateway.isAvailable) return Future.value();
    final last = _lastAutoCheck;
    if (last != null && _now().difference(last) < autoCheckInterval) {
      return Future.value();
    }
    _lastAutoCheck = _now();
    return _checkAndDownload();
  }

  /// 手动检查（设置/关于页「检查热更新」）：不受节流。
  Future<HotUpdateState> checkManually() async {
    if (!_gateway.isAvailable) {
      state.value = state.value.copyWith(
        phase: HotUpdatePhase.unavailable,
        message: '本包未带热更新器，装基线版后可用',
      );
      return state.value;
    }
    await _checkAndDownload();
    return state.value;
  }

  Future<void> _checkAndDownload() {
    // 单飞：启动与回前台撞上只跑一轮。
    return _inFlight ??= _run().whenComplete(() => _inFlight = null);
  }

  Future<void> _run() async {
    try {
      final current = await _gateway.currentPatch();
      state.value = state.value.copyWith(
        phase: HotUpdatePhase.checking,
        currentPatch: current,
        message: '',
      );
      if (!await _gateway.hasUpdate()) {
        state.value = state.value.copyWith(
          phase: HotUpdatePhase.upToDate,
          currentPatch: current,
          message: '已是最新',
        );
        return;
      }
      await _gateway.download();
      final next = await _gateway.nextPatch();
      state.value = state.value.copyWith(
        phase: HotUpdatePhase.restartRequired,
        currentPatch: current,
        nextPatch: next,
        message: '热更新已下载，重启软件即生效，不用重装',
      );
      AppLog.i('hot_update', '补丁已下载 current=$current next=$next');
    } catch (error) {
      // 检查/下载失败不打扰：连不上补丁服务器只是没补丁，
      // 下轮自动再试（回滚同理，服务端回滚后下轮查到即退）。
      state.value = state.value.copyWith(
        phase: HotUpdatePhase.failed,
        message: '热更新检查失败，稍后自动再试',
      );
      AppLog.w('hot_update', '检查/下载失败', error: error);
    }
  }

  /// 补丁落盘后弹一次重启确认；用户选稍后就下次打开自动生效，
  /// 本次进程内不再弹。返回是否已发起重启。
  Future<bool> promptRestartIfNeeded(BuildContext context) async {
    if (state.value.phase != HotUpdatePhase.restartRequired ||
        _restartPromptShown) {
      return false;
    }
    _restartPromptShown = true;
    final patch = state.value.nextPatch;
    final choice = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('热更新已备好'),
        content: Text(
          patch == null
              ? '新补丁已下载完成。\n\n现在重启软件就立刻生效，不用重装；'
                    '不重启的话，下次打开自动生效。'
              : '补丁$patch 已下载完成。\n\n现在重启软件就立刻生效，不用重装；'
                    '不重启的话，下次打开自动生效。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('下次打开时生效'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('立即重启'),
          ),
        ],
      ),
    );
    if (choice != true) return false;
    return restartNow();
  }

  /// 换进程重启（现成 CoreRestartActivity 桥，换核同路）。
  /// 刮削前台保活会让进程不死，必须走这里主动重启，
  /// 不能指望划掉重开。
  Future<bool> restartNow() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _restartChannel.invokeMethod<bool>('restart') ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// 根导航绑定：补丁下载完从根导航弹重启确认，任意页面都弹得到。
class HotUpdatePresenter with WidgetsBindingObserver {
  HotUpdatePresenter._();
  static final HotUpdatePresenter instance = HotUpdatePresenter._();

  GlobalKey<NavigatorState>? _navigatorKey;
  bool _listening = false;

  void bind(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey = navigatorKey;
    if (_listening) return;
    _listening = true;
    HotUpdateService.instance.state.addListener(_onState);
    WidgetsBinding.instance.addObserver(this);
    unawaited(HotUpdateService.instance.checkAutomatically());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回前台再查（6 小时节流在服务里），补丁不用等下次冷启动。
    if (state == AppLifecycleState.resumed) {
      unawaited(HotUpdateService.instance.checkAutomatically());
    }
  }

  void _onState() {
    if (HotUpdateService.instance.state.value.phase !=
        HotUpdatePhase.restartRequired) {
      return;
    }
    final context = _navigatorKey?.currentContext;
    if (context == null || !context.mounted) return;
    unawaited(HotUpdateService.instance.promptRestartIfNeeded(context));
  }
}
