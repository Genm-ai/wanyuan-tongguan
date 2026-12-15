// 热更新（2026-12-15 用户令「不用重装重启即生效」→「从仓库
// 热更新」，不用 Shorebird 账号）：补丁就是一份新的 Dart AOT
// libapp.so，清单与补丁文件都放公开仓库 fanren-apk-plugins
// （hotpatch/manifest.json + Release 资产，与插件市场/在线库/
// 核心市场同仓同镜像口径）。壳启动/回前台查清单，下载补丁验
// SHA-256 后经原生 fqapp/hot_patch 落到 filesDir，重启进程时
// 引擎优先加载补丁代码（--aot-shared-library-name，见
// HotPatch.kt），不用重装。原生/assets/权限变更仍须发整包，
// 补丁绑基线 versionCode+flavor+Flutter 版本，整包升级后旧
// 补丁自动失效；补丁启动崩两次原生自动回滚包内并拉黑。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'app_log.dart';
import 'app_variant.dart';

enum HotUpdatePhase {
  /// 本包不带更新器（非 Android）：静默。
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

/// 补丁通道网关：仓库补丁实现见 [RepoHotUpdateGateway]。
abstract interface class HotUpdateGateway {
  bool get isAvailable;
  Future<int?> currentPatch();
  Future<bool> hasUpdate();
  Future<void> download();
  Future<int?> nextPatch();
}

/// 非 Android 时的网关：恒不可用，全链静默。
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

/// 仓库补丁清单里的一条补丁。清单格式（hotpatch/manifest.json）：
/// {"version":1,"patches":[{flavor,baseVersionCode,baseVersion,
/// patch,flutter,url,mirrors,sha256,size,notes}]}。发布走
/// scripts/hot_update.sh pack 打包后上传 Release 并更新清单。
class HotPatchEntry {
  const HotPatchEntry({
    required this.flavor,
    required this.baseVersionCode,
    required this.patch,
    required this.flutterVersion,
    required this.urls,
    required this.sha256,
    required this.size,
    this.baseVersion = '',
    this.notes = '',
  });

  /// auth=鉴权版鸿蒙视界，test=测试版鸿蒙影视，两版补丁不串。
  final String flavor;

  /// 补丁绑定的基线整包 versionCode，不等不下。
  final int baseVersionCode;

  /// 补丁序号，同一基线内递增。
  final int patch;

  /// 打补丁用的 Flutter 版本，须与基线包引擎一致。
  final String flutterVersion;

  /// 下载地址（Release 资产直链 + 加速镜像），依次试。
  final List<String> urls;
  final String sha256;
  final int size;
  final String baseVersion;
  final String notes;

  static HotPatchEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final flavor = raw['flavor'];
    final base = raw['baseVersionCode'];
    final patch = raw['patch'];
    final flutter = raw['flutter'];
    final url = raw['url'];
    final sha = raw['sha256'];
    final size = raw['size'];
    if (flavor is! String ||
        base is! num ||
        patch is! num ||
        flutter is! String ||
        url is! String ||
        sha is! String ||
        size is! num) {
      return null;
    }
    final mirrors = raw['mirrors'];
    return HotPatchEntry(
      flavor: flavor,
      baseVersionCode: base.toInt(),
      patch: patch.toInt(),
      flutterVersion: flutter,
      urls: <String>[
        url,
        if (mirrors is List)
          ...mirrors.whereType<String>().where((u) => u.isNotEmpty),
      ],
      sha256: sha.toLowerCase(),
      size: size.toInt(),
      baseVersion: raw['baseVersion'] is String
          ? raw['baseVersion'] as String
          : '',
      notes: raw['notes'] is String ? raw['notes'] as String : '',
    );
  }
}

/// 从清单里挑本机能用的最新补丁：flavor/基线/Flutter 版本全对
/// 上、补丁号比当前已装的（在跑与已下载取大）新、不在启动崩溃
/// 黑名单里。挑不到回 null（已是最新或清单里没有本基线的补丁）。
HotPatchEntry? selectHotPatch(
  List<HotPatchEntry> entries, {
  required String flavor,
  required int baseVersionCode,
  required String flutterVersion,
  required int installedPatch,
  required Set<int> blacklist,
}) {
  HotPatchEntry? best;
  for (final entry in entries) {
    if (entry.flavor != flavor) continue;
    if (entry.baseVersionCode != baseVersionCode) continue;
    if (entry.flutterVersion != flutterVersion) continue;
    if (entry.patch <= installedPatch) continue;
    if (blacklist.contains(entry.patch)) continue;
    if (entry.urls.isEmpty || entry.sha256.length != 64 || entry.size <= 0) {
      continue;
    }
    if (best == null || entry.patch > best.patch) best = entry;
  }
  return best;
}

/// ELF 魔数 + 64 位小端 + e_machine=AArch64，与原生 install 同闸，
/// Dart 侧先挡错包/半截文件，不把坏文件交原生落盘。
bool isArm64ElfHead(List<int> head) {
  if (head.length < 20) return false;
  if (head[0] != 0x7F ||
      head[1] != 0x45 ||
      head[2] != 0x4C ||
      head[3] != 0x46) {
    return false;
  }
  if (head[4] != 2 || head[5] != 1) return false;
  final machine = head[18] | (head[19] << 8);
  return machine == 183;
}

/// 仓库补丁网关：清单放公开仓 fanren-apk-plugins 的
/// hotpatch/manifest.json，直连→jsDelivr→加速前缀依次兜底
/// （与核心市场/插件市场同口径）；补丁文件走同仓 Release 资产。
class RepoHotUpdateGateway implements HotUpdateGateway {
  RepoHotUpdateGateway({http.Client? client, MethodChannel? channel})
    : _client = client ?? http.Client(),
      _channel = channel ?? const MethodChannel('fqapp/hot_patch');

  /// 基线包的 Flutter 版本，补丁必须同版本打包（libapp.so 与
  /// 引擎强绑定）。升 SDK 发新基线时同步改这里与 CI 的
  /// FLUTTER_VERSION。
  static const flutterVersion = '3.50.0';

  static const manifestUrls = <String>[
    'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/hotpatch/manifest.json',
    'https://cdn.jsdelivr.net/gh/hoyittvggfh45/fanren-apk-plugins@main/hotpatch/manifest.json',
    'https://gh-proxy.com/https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/hotpatch/manifest.json',
    'https://gh-proxy.playdreamer.cn/https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/hotpatch/manifest.json',
  ];

  final http.Client _client;
  final MethodChannel _channel;

  Map<String, Object?>? _status;
  HotPatchEntry? _pending;

  @override
  bool get isAvailable => Platform.isAndroid;

  String get _flavor => kHmysTest ? 'test' : 'auth';

  Future<Map<String, Object?>> _readStatus({bool refresh = false}) async {
    if (!refresh && _status != null) return _status!;
    final raw = await _channel.invokeMapMethod<String, Object?>('status');
    return _status = raw ?? const <String, Object?>{};
  }

  static int _intOf(Object? value) => value is num ? value.toInt() : 0;

  @override
  Future<int?> currentPatch() async {
    final running = _intOf((await _readStatus())['runningPatch']);
    return running > 0 ? running : null;
  }

  @override
  Future<int?> nextPatch() async {
    final next = _intOf((await _readStatus(refresh: true))['nextPatch']);
    return next > 0 ? next : null;
  }

  @override
  Future<bool> hasUpdate() async {
    final status = await _readStatus(refresh: true);
    final running = _intOf(status['runningPatch']);
    final next = _intOf(status['nextPatch']);
    final installed = running > next ? running : next;
    final blacklist = <int>{
      if (status['blacklist'] is List)
        ...(status['blacklist'] as List).whereType<num>().map((e) => e.toInt()),
    };
    final entries = await _fetchManifest();
    _pending = selectHotPatch(
      entries,
      flavor: _flavor,
      baseVersionCode: _intOf(status['baseVersionCode']),
      flutterVersion: flutterVersion,
      installedPatch: installed,
      blacklist: blacklist,
    );
    if (_pending != null) return true;
    // 已下载待重启的补丁比在跑的新：也算有更新，download 空转，
    // 服务层据 nextPatch 进待重启弹确认，不误报已是最新。
    return next > running;
  }

  Future<List<HotPatchEntry>> _fetchManifest() async {
    Object? lastError;
    var allNotFound = true;
    for (final url in manifestUrls) {
      try {
        final response = await _client
            .get(Uri.parse(url), headers: const {'Cache-Control': 'no-cache'})
            .timeout(const Duration(seconds: 20));
        if (response.statusCode == 404) {
          // 单个镜像 404 先换下一个；全源 404 才是清单还没上架。
          continue;
        }
        allNotFound = false;
        if (response.statusCode != 200) {
          throw HttpException('清单 HTTP ${response.statusCode}');
        }
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        final patches = decoded is Map ? decoded['patches'] : null;
        if (patches is! List) return const <HotPatchEntry>[];
        return patches
            .map(HotPatchEntry.fromJson)
            .whereType<HotPatchEntry>()
            .toList();
      } catch (error) {
        allNotFound = false;
        lastError = error;
      }
    }
    // 清单还没上架（仓库里暂无 hotpatch/）：不是故障，当没有
    // 补丁静默等发布，不刷失败态。
    if (allNotFound) return const <HotPatchEntry>[];
    throw lastError ?? StateError('补丁清单拉不到');
  }

  @override
  Future<void> download() async {
    final entry = _pending;
    if (entry == null) return;
    final dir = await Directory.systemTemp.createTemp('hotpatch_');
    final file = File('${dir.path}/libapp.so');
    try {
      Object? lastError;
      var downloaded = false;
      for (final url in entry.urls) {
        try {
          await _downloadTo(url, file);
          await _verify(file, entry);
          downloaded = true;
          break;
        } catch (error) {
          lastError = error;
          if (await file.exists()) await file.delete();
        }
      }
      if (!downloaded) {
        throw lastError ?? StateError('补丁下载失败');
      }
      final ok = await _channel.invokeMethod<bool>('install', <String, Object?>{
        'patch': entry.patch,
        'baseVersionCode': entry.baseVersionCode,
        'flavor': entry.flavor,
        'sha256': entry.sha256,
        'path': file.path,
      });
      if (ok != true) throw StateError('补丁落盘被原生拒绝');
      _pending = null;
      _status = null;
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  Future<void> _downloadTo(String url, File file) async {
    final request = http.Request('GET', Uri.parse(url));
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('补丁 HTTP ${response.statusCode}');
    }
    final sink = file.openWrite();
    try {
      await response.stream.timeout(const Duration(seconds: 60)).pipe(sink);
    } finally {
      await sink.close();
    }
  }

  Future<void> _verify(File file, HotPatchEntry entry) async {
    final length = await file.length();
    if (length != entry.size) {
      throw StateError('补丁大小不对 $length != ${entry.size}');
    }
    final head = await file.openRead(0, 20).first;
    if (!isArm64ElfHead(head)) throw StateError('补丁不是 arm64 libapp.so');
    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString() != entry.sha256) {
      throw StateError('补丁 SHA-256 校验不过');
    }
  }
}

class HotUpdateService {
  HotUpdateService({HotUpdateGateway? gateway, DateTime Function()? now})
    : _gateway =
          gateway ??
          (Platform.isAndroid
              ? RepoHotUpdateGateway()
              : const UnavailableHotUpdateGateway()),
      _now = now ?? DateTime.now;

  static final HotUpdateService instance = HotUpdateService();

  /// 自动检查节流：启动查一次，回前台距上次满 6 小时才再查，
  /// 补丁检查走网络不许每次切回都打。手动检查不受节流。
  static const autoCheckInterval = Duration(hours: 6);

  static const _restartChannel = MethodChannel('fqapp/core_restart');
  static const _patchChannel = MethodChannel('fqapp/hot_patch');

  final HotUpdateGateway _gateway;
  final DateTime Function() _now;
  final ValueNotifier<HotUpdateState> state = ValueNotifier(
    const HotUpdateState(),
  );

  Future<void>? _inFlight;
  DateTime? _lastAutoCheck;
  bool _restartPromptShown = false;
  bool _bootConfirmed = false;

  bool get isAvailable => _gateway.isAvailable;

  /// 版本展示口径：基线版号 + 补丁号，如 2026.12.134·补丁3。
  static String versionLabel(String baseVersion, int? patch) =>
      patch == null ? baseVersion : '$baseVersion·补丁$patch';

  /// 首帧后确认本补丁启动成功，清原生启动尝试计数；补丁若把
  /// 启动弄崩、走不到这里，连续两次原生自动回滚包内代码。
  Future<void> confirmBoot() async {
    if (_bootConfirmed || !Platform.isAndroid) return;
    _bootConfirmed = true;
    try {
      await _patchChannel.invokeMethod<bool>('confirmBoot');
    } catch (_) {
      // 确认失败不挡使用；下次启动计数多一次，仍有回滚余量。
    }
  }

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
        message: '本平台不支持热更新',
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
      // 检查/下载失败不打扰：连不上仓库只是没补丁，下轮自动再试。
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
    // bind 在首帧后调：走到这里说明补丁代码已成功跑起界面，
    // 确认启动清原生回滚计数，再查有没有更新的补丁。
    unawaited(HotUpdateService.instance.confirmBoot());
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
