import 'dart:async';

import 'site_category.dart';
import 'site_recycle_bin.dart';
import 'source_detect.dart';
import 'source_registry.dart';

/// 源检测判死自动卸载（12.95 用户令「源检测 检测死链无法打开无法
/// 播放自动卸载删除」）。
///
/// 口径：
/// - 全链检测：分类能打开、出列表、详情能开、播放地址能取到
///   （真播不验，取流地址为准），走 [SourceDetectService.detect]
///   深检 + 验播放；
/// - 多轮复核：单轮失效不删，连续 [rounds] 轮全失效才判死；
///   任一轮可用/部分可用即活；
/// - 盾挡/验证类失败（403、Cloudflare、验证码…）判「无法判定」
///   不删——站还活着，只是挡检测；
/// - 整批多数站都是连接类失败时按断网论，整批不删（防断网
///   一键清库）；
/// - 判死站一律自动卸载进回收站（2026-12-16 用户令「源检测
///   功能，失效的站点进行卸载删除」：内置站不再只报告，与导入/
///   插件站同口径；2026-12-12 用户令回收站可恢复，清空回收
///   站才真删，内置站清空时真删模块、可从内置模块页装回），
///   出清单报告（删了哪些、原因），中途可停、已删如实列。
///   网盘站是登录态站、不卸载。
enum PurgeVerdict { alive, dead, unknown }

/// 单站多轮结果归类（纯函数，单测覆盖）。
PurgeVerdict purgeVerdictOf(List<DetectOutcome> rounds) {
  if (rounds.isEmpty) return PurgeVerdict.unknown;
  for (final outcome in rounds) {
    if (outcome.state == DetectState.ok || outcome.state == DetectState.part) {
      return PurgeVerdict.alive;
    }
  }
  // 盾挡/验证：任一轮命中就不判死。
  for (final outcome in rounds) {
    if (_looksShielded(outcome)) return PurgeVerdict.unknown;
  }
  // 壳侧失败（客户端建不出来/代码文件缺失/jar 指纹或类对不上/
  // 运行时未就绪）：这是 app 链路或装载状态坏，不是站点死了，
  // 任一轮命中就不判死——否则一次装载事故会被源检测放大成
  // 整批活站被卸载（2026-12-16 分片D定根）。
  for (final outcome in rounds) {
    if (purgeLooksShellFailure(outcome)) return PurgeVerdict.unknown;
  }
  if (rounds.every((o) => o.state == DetectState.dead)) {
    return PurgeVerdict.dead;
  }
  return PurgeVerdict.unknown;
}

bool _looksShielded(DetectOutcome outcome) {
  final text = [
    outcome.detail,
    for (final step in outcome.steps) step.detail,
  ].join(' ').toLowerCase();
  return text.contains('403') ||
      text.contains('cloudflare') ||
      text.contains('captcha') ||
      text.contains('验证码') ||
      text.contains('人机') ||
      text.contains('盾') ||
      text.contains('challenge') ||
      text.contains('just a moment');
}

/// 连接类失败（断网/抖动特征）：整批占比过高时不删。
bool purgeLooksNetworkFailure(DetectOutcome outcome) {
  final text = [
    outcome.detail,
    for (final step in outcome.steps) step.detail,
  ].join(' ').toLowerCase();
  return text.contains('socket') ||
      text.contains('connection') ||
      text.contains('timed out') ||
      text.contains('timeout') ||
      text.contains('超时') ||
      text.contains('network') ||
      text.contains('连接') ||
      text.contains('remote end closed') ||
      text.contains('handshake') ||
      text.contains('dns') ||
      text.contains('failed host lookup') ||
      text.contains('failed to resolve') ||
      text.contains('name or service not known') ||
      text.contains('ssl') ||
      text.contains('certificate') ||
      text.contains('proxyerror') ||
      text.contains('proxy error') ||
      text.contains('bad gateway') ||
      text.contains('service unavailable') ||
      text.contains('gateway timeout') ||
      text.contains('http 502') ||
      text.contains('http 503') ||
      text.contains('http 504') ||
      text.contains('remote disconnected') ||
      text.contains('broken pipe') ||
      text.contains('eof occurred') ||
      text.contains('请求不通') ||
      text.contains('无网络');
}

/// 壳侧失败特征：失败在 app 链路/装载状态，不在站点本身。
/// 这类结果一律「无法判定」不判死（见 purgeVerdictOf）。
bool purgeLooksShellFailure(DetectOutcome outcome) {
  final text = [
    outcome.detail,
    for (final step in outcome.steps) step.detail,
  ].join(' ').toLowerCase();
  return text.contains('客户端建不出来') ||
      text.contains('站源当前不可用') ||
      text.contains('py 文件不存在') ||
      text.contains('js 文件不存在') ||
      text.contains('书源文件不存在') ||
      text.contains('缺少 jar 规格') ||
      text.contains('缺少插件指针') ||
      text.contains('jar md5') ||
      text.contains('jar 文件不存在') ||
      text.contains('未找到站点类') ||
      text.contains('运行时未就绪') ||
      text.contains('桥未就绪') ||
      text.contains('检测出错') ||
      text.contains('检测异常');
}

/// 回收站 zone 口径：内置站 builtin（清空真删模块）、指针型
/// 插件站 plugin（清空卸插件本体防对账复活）、其余 import。
String purgeRecycleZoneOf(SourceEntry? entry) {
  if (entry == null) return 'import';
  // zone 以登记行权威标记为准（siteZoneOfEntry）：插件库装的
  // sqlManaged 行归 plugin，不许按「sqlManaged=内置」误归
  // builtin——误归后清空回收站会走 uninstallBuiltinSite 真删
  // 内置同站模块，连累内置区（2026-12-16 分片D定根）。
  final zone = siteZoneOfEntry(entry);
  if (zone != 'import') return zone;
  if (entry.kind == SourceKind.builtinDrama || entry.extra['seedId'] != null) {
    return 'builtin';
  }
  return 'import';
}

SiteRecycleEntry _recycleEntryOf(
  String id,
  String name,
  SourceEntry? entry,
  int now,
) => SiteRecycleEntry(
  id: id,
  name: name,
  zone: purgeRecycleZoneOf(entry),
  group: siteGridAutoAdult(name: name, groupIsAdult: false)
      ? 'adultFilmOther'
      : 'video',
  origin: '源检测自动删除',
  deletedAtMs: now,
);

/// 一键检测报告「卸载失效站」执行口（2026-12-16 用户令）：
/// 报告里的失效只是单轮快检（deep=false、不验播放）结果，
/// 不许直接卸载——先按判死口径三轮深检复核（与源检测页
/// 同一 SourcePurgeService.run），三轮全失效才移入回收站
/// （可恢复）；盾挡/壳侧失败不删、网盘站不删；整批多数
/// 连接失败按断网论整批不删。单轮快检里客户端建不出来/
/// 代码文件缺失这类 app 链路失败此前会被直接当死站整批
/// 卸载（2026-12-16 分片D定根）。
/// 返回 (卸载数, 是否断网中止, 盾挡跳过数)。
Future<({int removed, bool networkAbort, int shieldedSkipped})>
uninstallDeadOutcomes(
  List<DetectOutcome> outcomes, {
  SourceEntry? Function(String id)? lookup,
  Future<void> Function(List<SiteRecycleEntry> entries)? addToBin,
  Future<DetectOutcome> Function(SourceEntry entry)? detectOne,
}) async {
  final dead = [
    for (final outcome in outcomes)
      if (outcome.state == DetectState.dead) outcome,
  ];
  if (dead.isEmpty) {
    return (removed: 0, networkAbort: false, shieldedSkipped: 0);
  }
  final networkFails = outcomes.where(purgeLooksNetworkFailure).length;
  if (outcomes.length >= 5 &&
      networkFails / outcomes.length > SourcePurgeService.networkAbortRatio) {
    return (removed: 0, networkAbort: true, shieldedSkipped: 0);
  }
  SourceEntry? find(String id) {
    if (lookup != null) return lookup(id);
    final registry = SourceRegistry.instance;
    return registry.customById(id) ??
        registry.builtinEntries().where((e) => e.id == id).firstOrNull;
  }

  var shielded = 0;
  final targets = <SourceEntry>[];
  final seen = <String>{};
  for (final outcome in dead) {
    if (_looksShielded(outcome) || purgeLooksShellFailure(outcome)) {
      shielded++;
      continue;
    }
    if (!seen.add(outcome.siteId)) continue;
    final entry = find(outcome.siteId);
    if (entry == null || entry.kind == SourceKind.cloudDrive) continue;
    targets.add(entry);
  }
  if (targets.isEmpty) {
    return (removed: 0, networkAbort: false, shieldedSkipped: shielded);
  }
  final report = await SourcePurgeService.run(
    targets,
    detectOne: detectOne,
    // 回收站条目由本口按 zone 组装后统一入箱，run 的默认
    // 入箱关掉防重复。
    deleteBatch: (_) async => 0,
  );
  if (report.networkAbort) {
    return (removed: 0, networkAbort: true, shieldedSkipped: shielded);
  }
  final now = DateTime.now().millisecondsSinceEpoch;
  final entries = [
    for (final site in report.deleted)
      _recycleEntryOf(site.entry.id, site.entry.name, site.entry, now),
  ];
  if (entries.isNotEmpty) {
    if (addToBin != null) {
      await addToBin(entries);
    } else {
      await SiteRecycleBin.instance.addAll(entries);
    }
  }
  return (
    removed: entries.length,
    networkAbort: false,
    shieldedSkipped: shielded,
  );
}

class PurgeSiteReport {
  const PurgeSiteReport({
    required this.entry,
    required this.verdict,
    required this.rounds,
    required this.deleted,
    required this.reason,
  });

  final SourceEntry entry;
  final PurgeVerdict verdict;
  final int rounds;
  final bool deleted;
  final String reason;
}

class PurgeReport {
  const PurgeReport({
    required this.sites,
    required this.cancelled,
    required this.networkAbort,
  });

  final List<PurgeSiteReport> sites;
  final bool cancelled;

  /// 整批连接失败占比过高、按断网论整批不删。
  final bool networkAbort;

  List<PurgeSiteReport> get deleted => sites.where((s) => s.deleted).toList();

  String get summaryText {
    final lines = <String>[
      if (networkAbort) '多数站点连接失败，疑似断网，本轮不删除任何站点',
      if (cancelled) '检测已中途停止，以下为已完成部分',
      '共检测 ${sites.length} 个站，自动卸载进回收站 ${deleted.length} 个（站点列表回收站可恢复）',
      for (final site in deleted) '已移入回收站：${site.entry.name}（${site.reason}）',
      for (final site in sites)
        if (!site.deleted && site.verdict == PurgeVerdict.dead)
          '判死未删：${site.entry.name}（${site.reason}）',
    ];
    return lines.join('\n');
  }
}

/// 判死清理跑批：限并发、带进度、可取消。
class SourcePurgeService {
  SourcePurgeService._();

  /// 判死所需连续失效轮数。
  static const int rounds = 3;

  /// 并发上限（源码类站要起运行时，压着跑）。
  static const int concurrency = 4;

  /// 整批连接失败占比超过此值按断网论、不删。
  static const double networkAbortRatio = 0.6;

  static Future<PurgeReport> run(
    List<SourceEntry> targets, {
    void Function(int done, int total, String name)? onProgress,
    bool Function()? isCancelled,
    Future<DetectOutcome> Function(SourceEntry entry)? detectOne,
    Future<int> Function(List<String> ids)? deleteBatch,
  }) async {
    final detect =
        detectOne ??
        (entry) => SourceDetectService.detect(
          entry,
          deep: true,
          withRisk: false,
          verifyPlay: true,
        );
    final outcomes = <String, List<DetectOutcome>>{};
    var done = 0;
    var cursor = 0;

    Future<void> checkOne(SourceEntry entry) async {
      final roundsOfSite = <DetectOutcome>[];
      outcomes[entry.id] = roundsOfSite;
      for (var round = 0; round < rounds; round++) {
        if (isCancelled?.call() ?? false) return;
        DetectOutcome outcome;
        try {
          outcome = await detect(entry).timeout(
            const Duration(seconds: 120),
            onTimeout: () => DetectOutcome(
              siteId: entry.id,
              name: entry.name,
              kindLabel: entry.kind.label,
              state: DetectState.none,
              passed: 0,
              total: 0,
              detail: '检测超时',
              ms: 0,
              steps: const [],
            ),
          );
        } catch (error) {
          outcome = DetectOutcome(
            siteId: entry.id,
            name: entry.name,
            kindLabel: entry.kind.label,
            state: DetectState.none,
            passed: 0,
            total: 0,
            detail: '检测异常：$error',
            ms: 0,
            steps: const [],
          );
        }
        roundsOfSite.add(outcome);
        // 任一轮活/盾挡就不用再复核。
        if (purgeVerdictOf(roundsOfSite) != PurgeVerdict.dead &&
            outcome.state != DetectState.dead) {
          break;
        }
        if (_looksShielded(outcome) || purgeLooksShellFailure(outcome)) break;
      }
      done++;
      onProgress?.call(done, targets.length, entry.name);
    }

    Future<void> worker() async {
      while (true) {
        if (isCancelled?.call() ?? false) return;
        final index = cursor++;
        if (index >= targets.length) return;
        await checkOne(targets[index]);
      }
    }

    final lanes = targets.length < concurrency ? targets.length : concurrency;
    if (lanes > 0) {
      await Future.wait([for (var i = 0; i < lanes; i++) worker()]);
    }
    final cancelled = isCancelled?.call() ?? false;

    // 断网保护：已检站里连接类失败占比过高，整批不删。
    final checked = outcomes.values.where((r) => r.isNotEmpty).toList();
    final networkFails = checked
        .where((r) => r.every(purgeLooksNetworkFailure))
        .length;
    final networkAbort =
        checked.length >= 5 &&
        networkFails / checked.length > networkAbortRatio;

    final reports = <PurgeSiteReport>[];
    final toDelete = <String>[];
    for (final entry in targets) {
      final roundsOfSite = outcomes[entry.id] ?? const <DetectOutcome>[];
      if (roundsOfSite.isEmpty) continue;
      final verdict = purgeVerdictOf(roundsOfSite);
      final lastDetail = roundsOfSite.last.detail;
      // 内置/导入/插件站判死同口径卸载进回收站（2026-12-16
      // 用户令）；网盘站是登录态站不卸载。
      final willDelete =
          verdict == PurgeVerdict.dead &&
          entry.kind != SourceKind.cloudDrive &&
          !networkAbort;
      if (willDelete) toDelete.add(entry.id);
      reports.add(
        PurgeSiteReport(
          entry: entry,
          verdict: verdict,
          rounds: roundsOfSite.length,
          deleted: willDelete,
          reason: verdict == PurgeVerdict.dead
              ? '${roundsOfSite.length} 轮全链失败：$lastDetail'
              : lastDetail,
        ),
      );
    }
    if (toDelete.isNotEmpty) {
      if (deleteBatch != null) {
        await deleteBatch(toDelete);
      } else {
        // 默认进回收站软删（可恢复），清空回收站才真删。
        final now = DateTime.now().millisecondsSinceEpoch;
        await SiteRecycleBin.instance.addAll([
          for (final entry in targets)
            if (toDelete.contains(entry.id))
              _recycleEntryOf(entry.id, entry.name, entry, now),
        ]);
      }
    }
    return PurgeReport(
      sites: reports,
      cancelled: cancelled,
      networkAbort: networkAbort,
    );
  }
}
