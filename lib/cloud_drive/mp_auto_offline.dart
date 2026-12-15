/// MP 式自动化离线（2026-12-14 用户定版：照 MoviePilot
/// 自动化逻辑，演员库磁力订阅自动化离线 + TG 通知入库；
/// 段德收磁力建任务、壳拉任务落网盘；Telegram-115bot
/// 功能全集口径）。
///
/// 链路：订阅女优/番号 → 后台查新磁力（库内磁力+增量层+
/// JavDB 磁力站补）→ 自动提交已登录网盘离线（115 优先、
/// PikPak 备选，额度上限 1500、按番号去重、已离线跳过）
/// → 离线完成自动清广告垃圾 → 触发网盘刮削（智能分类+
/// STRM 虚拟库既有链）→ TG 群入库通知（刮削通知链复用）。
/// 段德/面板建的云端任务（磁力/ed2k/迅雷/FTP/HTTPS、番号
/// 下载、RSS、目录同步）壳拉下来同路执行并回报状态。
/// 没登录网盘不跑、任务留等待并明示原因。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../actress/actress_adapter_http.dart' show ContentHttp;
import '../actress/actress_database.dart';
import '../actress/actress_film_library.dart';
import '../actress/actress_magnet_import.dart';
import '../actress/actress_magnet_web_sources.dart';
import '../actress/actress_models.dart' show canonicalAvCodeKey;
import '../actress/javdb_api.dart';
import '../auth/tg_group_auth.dart';
import 'auto_offline.dart';
import 'cloud_115_offline.dart';
import 'cloud_drive_factory.dart';
import 'cloud_drive_types.dart';
import 'cloud_provider_pikpak.dart' show PikPakOfflineTask;
import 'cloud_providers.dart' show CloudDriveException;
import 'magnet_offline.dart';
import 'pan_scrape_auto_queue.dart';
import 'pan_scrape_tg_notify.dart';

enum MpSubKind { actress, code }

class MpSubscription {
  const MpSubscription({
    required this.kind,
    required this.key,
    required this.name,
    this.personId = 0,
    this.code = '',
    this.enabled = true,
    this.createdMs = 0,
    this.lastCheckMs = 0,
    this.movieId = '',
    this.cover = '',
  });
  final MpSubKind kind;
  final String key;
  final String name;
  final int personId;
  final String code;
  final bool enabled;
  final int createdMs;
  final int lastCheckMs;

  /// 磁力站（JavDB）作品 id：发现列表卡片订阅时带上，查新
  /// 按 id 直取该作磁力，不靠番号重搜（重搜会搜不到/串作）。
  final String movieId;
  final String cover;
  MpSubscription copyWith({
    bool? enabled, int? lastCheckMs, String? movieId, String? cover,
    String? name,
  }) => MpSubscription(
    kind: kind, key: key, name: name ?? this.name, personId: personId,
    code: code,
    enabled: enabled ?? this.enabled, createdMs: createdMs,
    lastCheckMs: lastCheckMs ?? this.lastCheckMs,
    movieId: movieId ?? this.movieId, cover: cover ?? this.cover,
  );
  Map<String, dynamic> toJson() => {
    'kind': kind.name, 'key': key, 'name': name, 'personId': personId,
    'code': code, 'enabled': enabled, 'createdMs': createdMs,
    'lastCheckMs': lastCheckMs, 'movieId': movieId, 'cover': cover,
  };
  factory MpSubscription.fromJson(Map<String, dynamic> j) => MpSubscription(
    kind: j['kind'] == 'code' ? MpSubKind.code : MpSubKind.actress,
    key: '${j['key'] ?? ''}', name: '${j['name'] ?? ''}',
    personId: (j['personId'] as num?)?.toInt() ?? 0,
    code: '${j['code'] ?? ''}', enabled: j['enabled'] != false,
    createdMs: (j['createdMs'] as num?)?.toInt() ?? 0,
    lastCheckMs: (j['lastCheckMs'] as num?)?.toInt() ?? 0,
    movieId: '${j['movieId'] ?? ''}', cover: '${j['cover'] ?? ''}',
  );
}

enum MpTaskStatus { waiting, offlining, ingested, failed }

extension MpTaskStatusLabel on MpTaskStatus {
  String get label => switch (this) {
    MpTaskStatus.waiting => '等待',
    MpTaskStatus.offlining => '离线中',
    MpTaskStatus.ingested => '已入库',
    MpTaskStatus.failed => '失败',
  };
}

class MpAutoTask {
  const MpAutoTask({
    required this.id,
    required this.code,
    required this.title,
    this.actress = '',
    this.cover = '',
    this.link = '',
    this.provider = '',
    this.status = MpTaskStatus.waiting,
    this.message = '',
    this.retries = 0,
    this.source = 'subscribe',
    this.cloudId = '',
    this.updatedMs = 0,
    this.adCleaned = 0,
    this.failedLink = '',
  });
  final String id;
  final String code;
  final String title;
  final String actress;
  final String cover;
  final String link;
  final String provider;
  final MpTaskStatus status;
  final String message;
  final int retries;
  final String source;
  final String cloudId;
  final int updatedMs;
  final int adCleaned;

  /// 上次离线失败的那条链接：重试时优先换一条别的磁力，
  /// 不拿死磁力反复交（2026-12-15 用户截图等待 29 条全是
  /// 「离线失败，自动重试」）。
  final String failedLink;
  String get codeKey => canonicalAvCodeKey(code);
  MpAutoTask copyWith({
    String? link, String? provider, MpTaskStatus? status, String? message,
    int? retries, int? updatedMs, int? adCleaned, String? failedLink,
  }) => MpAutoTask(
    id: id, code: code, title: title, actress: actress, cover: cover,
    link: link ?? this.link, provider: provider ?? this.provider,
    status: status ?? this.status, message: message ?? this.message,
    retries: retries ?? this.retries, source: source, cloudId: cloudId,
    updatedMs: updatedMs ?? this.updatedMs,
    adCleaned: adCleaned ?? this.adCleaned,
    failedLink: failedLink ?? this.failedLink,
  );
  Map<String, dynamic> toJson() => {
    'id': id, 'code': code, 'title': title, 'actress': actress,
    'cover': cover, 'link': link, 'provider': provider,
    'status': status.name, 'message': message, 'retries': retries,
    'source': source, 'cloudId': cloudId, 'updatedMs': updatedMs,
    'adCleaned': adCleaned, 'failedLink': failedLink,
  };
  factory MpAutoTask.fromJson(Map<String, dynamic> j) => MpAutoTask(
    id: '${j['id'] ?? ''}', code: '${j['code'] ?? ''}',
    title: '${j['title'] ?? ''}', actress: '${j['actress'] ?? ''}',
    cover: '${j['cover'] ?? ''}', link: '${j['link'] ?? ''}',
    provider: '${j['provider'] ?? ''}',
    status: MpTaskStatus.values.firstWhere(
      (e) => e.name == j['status'], orElse: () => MpTaskStatus.waiting),
    message: '${j['message'] ?? ''}',
    retries: (j['retries'] as num?)?.toInt() ?? 0,
    source: '${j['source'] ?? 'subscribe'}',
    cloudId: '${j['cloudId'] ?? ''}',
    updatedMs: (j['updatedMs'] as num?)?.toInt() ?? 0,
    adCleaned: (j['adCleaned'] as num?)?.toInt() ?? 0,
    failedLink: '${j['failedLink'] ?? ''}',
  );
}

/// 候选作品（订阅查新产出）。
typedef MpCandidate = ({
  String code, String title, String actress, String cover,
  List<String> links,
});

/// 广告垃圾判定（用户口径）：uu 网址类 mp4（域名文件名/
/// 品牌域名）、txt/html/apk/exe、mp4<80M 或 ≤30 秒。
/// 只清广告不动正片：带真番号的正片名不因域名前缀判。
bool mpIsAdGarbage(CloudDriveFile file) {
  if (file.isFolder) return false;
  final ext = fileExtension(file.name);
  if (panAutoAdExtensions.contains(ext)) return true;
  if (panFileIsSmallOrShortMp4Ad(file)) return true;
  if (panNameIsAdDomainFile(file.name)) return true;
  if (panNameHasAdBrandDomain(file.name)) return true;
  if (panNameHasAdKeyword(file.name) && ext == 'mp4' &&
      file.sizeBytes > 0 && file.sizeBytes < panSmallMp4AdMaxBytes) {
    return true;
  }
  return false;
}

/// 迅雷链接解码：thunder://base64(AA+url+ZZ) → 原 url。
String mpDecodeThunder(String link) {
  final t = link.trim();
  if (!t.toLowerCase().startsWith('thunder://')) return t;
  try {
    var b64 = t.substring('thunder://'.length);
    b64 = b64.padRight((b64.length + 3) ~/ 4 * 4, '=');
    var decoded = utf8.decode(base64.decode(b64));
    if (decoded.startsWith('AA')) decoded = decoded.substring(2);
    if (decoded.endsWith('ZZ')) {
      decoded = decoded.substring(0, decoded.length - 2);
    }
    return decoded.trim();
  } catch (_) {
    return t;
  }
}

/// 提交被拒是不是「等一等就好」的瞬时原因（115/PikPak
/// 离线并发/额度满、限流、登录失效、空间满）：这类不烧
/// 重试次数、不落失败——旧口径一律烧重试，离线中 68 条
/// 占满名额时后面几十条连交 3 轮全被判死（2026-12-15
/// 截图失败 33 条，文案还停在「磁力已获取等待提交」）。
bool mpSubmitFailureIsTransient(String message) {
  final m = message.toLowerCase();
  return [
    '额度', '配额', '上限', '任务数', '任务过多', '过多', '频繁',
    '限流', '繁忙', '登录', '登陆', '空间不足', '容量不足',
    'quota', 'limit', 'too many', 'rate', 'concurrent',
  ].any(m.contains);
}

/// 提交被拒是不是「任务已在网盘离线列表里」：这不是失
/// 败，继续轮询即可，不重复交、不烧重试。
bool mpSubmitFailureIsDuplicate(String message) {
  final m = message.toLowerCase();
  return [
    '已存在', '重复', '已添加', '已经添加', '已在离线',
    'already', 'duplicate',
  ].any(m.contains);
}

class MpRunResult {
  const MpRunResult({
    this.newTasks = 0, this.submitted = 0, this.ingested = 0,
    this.failed = 0, this.message = '',
  });
  final int newTasks;
  final int submitted;
  final int ingested;
  final int failed;
  final String message;
}

/// 等待任务的短周期重试间隔（2026-12-15 用户令订阅优化：
/// 订阅 189、等待 29，不能等 30 分钟定时才动）：已有磁力
/// 等提交的 5 分钟后再跑一轮；只等磁力出现的 15 分钟查
/// 一次；额度已满的等也没用，不排。无等待回 null。
Duration? mpWaitingRetryDelay(List<MpAutoTask> tasks) {
  var waitingLink = false;
  var waitingMagnet = false;
  for (final t in tasks) {
    if (t.status != MpTaskStatus.waiting) continue;
    if (t.link.isEmpty) {
      waitingMagnet = true;
    } else if (!t.message.contains('额度已达上限')) {
      waitingLink = true;
    }
  }
  if (waitingLink) return const Duration(minutes: 5);
  if (waitingMagnet) return const Duration(minutes: 15);
  return null;
}

/// 自动化离线编排器：依赖全注入（生产见 [MpAutoOfflineService]，
/// 测试注入假件）。
class MpAutoOfflineEngine {
  MpAutoOfflineEngine({
    required this.loadState,
    required this.saveState,
    required this.loggedProviders,
    required this.candidatesFor,
    required this.submit,
    required this.pollDone,
    required this.cleanAds,
    required this.ingest,
    this.wasSubmitted,
    this.markSubmitted,
    this.deletedKeys,
    this.quotaCap = 1500,
    this.maxRetries = 3,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<({List<MpSubscription> subs, List<MpAutoTask> tasks, int submittedTotal})>
  Function() loadState;
  final Future<void> Function(
    List<MpSubscription> subs, List<MpAutoTask> tasks, int submittedTotal)
  saveState;

  /// 已登录网盘 id 列表（pan115 在前优先）。
  final Future<List<String>> Function() loggedProviders;
  final Future<List<MpCandidate>> Function(MpSubscription sub) candidatesFor;

  /// 提交离线：回 true 成功，抛错/回 false 失败。
  final Future<bool> Function(String provider, String link, String title)
  submit;

  /// 轮询离线任务：done/failed/running/unknown。
  final Future<String> Function(MpAutoTask task) pollDone;

  /// 离线完成清广告：回清掉条数。
  final Future<int> Function(MpAutoTask task) cleanAds;

  /// 刮削入库+TG 群通知。
  final Future<void> Function(MpAutoTask task) ingest;
  final Future<bool> Function(String fingerprint)? wasSubmitted;
  final Future<void> Function(String fingerprint)? markSubmitted;

  /// 用户删掉的离线任务墓碑（番号键/任务 id，2026-12-15
  /// 用户令添加删除离线）：删了不能被订阅查新/云端任务
  /// 拉取复活，重新订阅该番号才解除。实时读，运行中途
  /// 删除也生效（不再提交/轮询该任务）。
  final Set<String> Function()? deletedKeys;

  bool _isDeleted(MpAutoTask t) {
    final deleted = deletedKeys?.call() ?? const <String>{};
    return deleted.contains(t.id) ||
        (t.codeKey.isNotEmpty && deleted.contains(t.codeKey));
  }

  /// 离线额度上限（用户口径 1500）：累计提交达上限不再交新。
  final int quotaCap;
  final int maxRetries;
  final DateTime Function() _now;

  Future<MpRunResult> runOnce({List<MpAutoTask> extraTasks = const []}) async {
    final state = await loadState();
    var subs = [...state.subs];
    var tasks = [...state.tasks];
    var submittedTotal = state.submittedTotal;
    var newTasks = 0, submitted = 0, ingested = 0, failed = 0;

    // 云端任务（段德/面板/RSS/同步）并入本地账本去重。
    for (final t in extraTasks) {
      if (_isDeleted(t)) continue;
      if (tasks.any((e) => e.id == t.id)) continue;
      tasks.insert(0, t);
      newTasks++;
    }

    final providers = await loggedProviders();

    // 增量落盘：129 实报订阅 13、等待 7、累计提交 0——旧链
    // 先逐个订阅串行查新（每号多源串行等满超时，一轮十几
    // 分钟跑不完），提交排在查新之后且全程只在轮末落盘，
    // 跑不完/被杀就永远提交 0。每步进展即落盘，界面实时
    // 看得到、进程被杀不丢。
    Future<void> persist() => saveState(subs, tasks, submittedTotal);

    // 本轮已交过的任务不再重复交：一轮里 submitWaiting 会
    // 被叫多次（先交存量、轮询失败重交、查新分批交），旧
    // 口径同一任务一轮能交两次、重试次数一轮烧两格。
    final attemptedThisRun = <String>{};
    // 撞上名额/限流墙后本轮不再提交：submitWaiting 一轮
    // 被叫多次，只 break 当前一趟，后面几趟还会拿其余
    // 任务继续撞墙。
    var submitWallHit = false;

    // 提交等待任务（额度内、顺序交不并行轰）。已有磁力的
    // 等待任务先交，不许被订阅查新堵在后面。
    Future<void> submitWaiting() async {
      if (providers.isEmpty || submitWallHit) return;
      for (var i = 0; i < tasks.length; i++) {
        var t = tasks[i];
        if (_isDeleted(t)) continue;
        if (t.status != MpTaskStatus.waiting) continue;
        if (t.link.isEmpty) continue; // 等磁力，查新补链后再交
        if (!attemptedThisRun.add(t.id)) continue;
        if (submittedTotal >= quotaCap) {
          tasks[i] = t.copyWith(
            message: '离线额度已达上限 $quotaCap，暂停提交',
            updatedMs: _now().millisecondsSinceEpoch,
          );
          continue;
        }
        // 115 优先、失败自动换 PikPak（都登录时），不让一
        // 家失败把任务卡死在等待。失败原因每轮现取现记、
        // 覆盖旧文案：旧口径提交回 false 时 message 不动，
        // 失败列表整排停在「磁力已获取，等待提交离线」，
        // 真因（额度/并发/登录/死链）全看不到。
        var provider = providers.first;
        var ok = false;
        var lastFailure = '';
        var duplicateProvider = '';
        for (final p in providers) {
          provider = p;
          final label = p == 'pan115' ? '115' : 'PikPak';
          try {
            ok = await submit(p, mpDecodeThunder(t.link), t.title);
            if (!ok) lastFailure = '$label提交失败，接口未给原因';
          } catch (e) {
            ok = false;
            final raw = MagnetOfflineSubmitter.failureMessageOf(e)
                .replaceFirst('提交失败：', '');
            lastFailure = '$label：$raw';
            if (mpSubmitFailureIsDuplicate(raw)) duplicateProvider = p;
          }
          if (ok) break;
        }
        if (ok) {
          submittedTotal++;
          submitted++;
          if (markSubmitted != null) {
            await markSubmitted!(offlineLinkFingerprint(t.link));
          }
          tasks[i] = t.copyWith(
            provider: provider, status: MpTaskStatus.offlining,
            message: '已提交${provider == 'pan115' ? '115' : 'PikPak'}离线',
            updatedMs: _now().millisecondsSinceEpoch,
          );
        } else if (duplicateProvider.isNotEmpty) {
          // 任务已在网盘离线列表：转离线中继续轮询，不算
          // 新提交、不烧重试。
          tasks[i] = t.copyWith(
            provider: duplicateProvider,
            status: MpTaskStatus.offlining,
            message: '已在${duplicateProvider == 'pan115' ? '115' : 'PikPak'}'
                '离线任务中，继续轮询',
            updatedMs: _now().millisecondsSinceEpoch,
          );
        } else if (mpSubmitFailureIsTransient(lastFailure)) {
          // 名额/额度/限流/登录类瞬时拒绝：留等待、不烧重
          // 试，本轮也不再拿后面的任务继续撞同一堵墙。
          tasks[i] = t.copyWith(
            message: '等待离线名额：$lastFailure，自动再交',
            updatedMs: _now().millisecondsSinceEpoch,
          );
          submitWallHit = true;
          await persist();
          break;
        } else if (t.retries < maxRetries) {
          tasks[i] = t.copyWith(
            retries: t.retries + 1,
            message: '提交失败：$lastFailure，'
                '自动重试 ${t.retries + 1}/$maxRetries',
            updatedMs: _now().millisecondsSinceEpoch,
          );
        } else {
          tasks[i] = t.copyWith(
            status: MpTaskStatus.failed,
            message: '提交失败：$lastFailure，可手动重试换磁力',
            updatedMs: _now().millisecondsSinceEpoch,
          );
          failed++;
        }
        await persist();
      }
    }

    // 轮询离线中：完成→清广告→刮削入库通知；失败→重试/落失败。
    Future<void> pollOfflining() async {
      if (providers.isEmpty) return;
      for (var i = 0; i < tasks.length; i++) {
        var t = tasks[i];
        if (_isDeleted(t)) continue;
        if (t.status != MpTaskStatus.offlining) continue;
        String poll;
        try {
          poll = await pollDone(t);
        } catch (_) {
          poll = 'unknown';
        }
        if (poll == 'done') {
          var cleaned = 0;
          try {
            cleaned = await cleanAds(t);
          } catch (_) {}
          t = t.copyWith(
            status: MpTaskStatus.ingested, adCleaned: cleaned,
            message: cleaned > 0 ? '已入库，清广告 $cleaned 个' : '已入库',
            updatedMs: _now().millisecondsSinceEpoch,
          );
          tasks[i] = t;
          ingested++;
          await persist();
          try {
            await ingest(t);
          } catch (_) {}
        } else if (poll == 'failed' || poll.startsWith('failed:')) {
          final reason = poll.length > 7 ? poll.substring(7).trim() : '';
          final reasonText = reason.isEmpty ? '' : '（$reason）';
          if (t.retries < maxRetries) {
            // 有订阅的番号：失败多半是这条磁力死了，清掉链
            // 让本轮查新换一条别的磁力再交（failedLink 记
            // 住死链，补链时避开）；没订阅的任务无处换链，
            // 保留原链本轮立即重交，不等下一轮定时。
            final hasSub = subs.any((s) =>
                s.enabled && s.kind == MpSubKind.code &&
                canonicalAvCodeKey(s.code) == t.codeKey);
            tasks[i] = t.copyWith(
              status: MpTaskStatus.waiting, retries: t.retries + 1,
              link: hasSub ? '' : t.link,
              failedLink: hasSub ? t.link : t.failedLink,
              message: hasSub
                  ? '离线失败$reasonText，自动换磁力重试 ${t.retries + 1}/$maxRetries'
                  : '离线失败$reasonText，自动重试 ${t.retries + 1}/$maxRetries',
              updatedMs: _now().millisecondsSinceEpoch,
            );
          } else {
            tasks[i] = t.copyWith(
              status: MpTaskStatus.failed,
              message: '离线失败$reasonText，可手动重试换磁力',
              updatedMs: _now().millisecondsSinceEpoch,
            );
            failed++;
          }
          await persist();
        }
      }
    }

    // 先交已有磁力的等待任务、再轮询、轮询失败的本轮立即
    // 重交，最后才订阅查新——查新再慢也堵不住等待队列
    // （2026-12-15 用户截图订阅 189、等待 29 全卡重试）。
    await submitWaiting();
    await pollOfflining();
    await submitWaiting();

    // 订阅查新（没登录网盘也先自动获取磁力建等待任务，
    // 登录后自动提交）：只查真正需要查的——番号订阅已有
    // 任务在离线中/已入库/等待且已有磁力时，再查磁力站
    // 纯属空跑，189 个订阅每轮全查一遍正是等待队列被堵
    // 的主因；只有没任务、等磁力、失败没链的才查。女优
    // 订阅要查新作品，恒查。各订阅并行查（上限 4 路），
    // 分批合并、每批合并完立即提交本批新建/补链任务，
    // 不等全部订阅查完才交。
    bool subNeedsCheck(MpSubscription sub) {
      if (sub.kind != MpSubKind.code) return true;
      final key = canonicalAvCodeKey(sub.code);
      if ((deletedKeys?.call() ?? const <String>{}).contains(key)) {
        return false;
      }
      final related = [for (final t in tasks) if (t.codeKey == key) t];
      if (related.isEmpty) return true;
      return related.any((t) =>
          (t.status == MpTaskStatus.waiting && t.link.isEmpty) ||
          (t.status == MpTaskStatus.failed && t.link.isEmpty));
    }

    final enabledIdx = [
      for (var i = 0; i < subs.length; i++)
        if (subs[i].enabled && subNeedsCheck(subs[i])) i,
    ];
    final knownCodes = {
      for (final t in tasks)
        if (t.codeKey.isNotEmpty) t.codeKey,
    };
    // 每批 4 个与并行路数对齐：批内最慢的查完就合并提交，
    // 不让后面几十个订阅的查新堵住本批已补好的磁力。
    const batchSize = 4;
    for (var start = 0; start < enabledIdx.length; start += batchSize) {
      final batch = enabledIdx.sublist(
          start,
          start + batchSize > enabledIdx.length
              ? enabledIdx.length
              : start + batchSize);
      final candByIdx = <int, List<MpCandidate>>{};
      var cursor = 0;
      Future<void> worker() async {
        while (cursor < batch.length) {
          final i = batch[cursor++];
          try {
            candByIdx[i] = await candidatesFor(subs[i])
                .timeout(const Duration(seconds: 90));
          } catch (_) {
            candByIdx[i] = const [];
          }
        }
      }

      await Future.wait([
        for (var w = 0; w < 4 && w < batch.length; w++) worker(),
      ]);
      for (final i in batch) {
        final sub = subs[i];
        subs[i] = sub.copyWith(lastCheckMs: _now().millisecondsSinceEpoch);
        for (final c in candByIdx[i] ?? const <MpCandidate>[]) {
          final key = canonicalAvCodeKey(c.code);
          if (key.isEmpty) continue;
          // 用户删过的番号不复活（女优订阅查到也跳过）。
          if ((deletedKeys?.call() ?? const <String>{}).contains(key)) {
            knownCodes.add(key);
            continue;
          }
          final links = [
            for (final l in c.links)
              (name: c.title, url: mpDecodeThunder(l)),
          ];
          if (knownCodes.contains(key)) {
            // 等磁力的等待任务（或失败没链的）：这轮查到磁
            // 力就补链，避开上次离线失败的死链换一条；只有
            // 死链一条时也补回去交，不让任务永远等磁力。
            final ti = tasks.indexWhere((t) =>
                t.codeKey == key &&
                t.link.isEmpty &&
                (t.status == MpTaskStatus.waiting ||
                    t.status == MpTaskStatus.failed));
            if (ti >= 0 && links.isNotEmpty) {
              final failedFp = tasks[ti].failedLink.isEmpty
                  ? ''
                  : offlineLinkFingerprint(tasks[ti].failedLink);
              final best = pickBestOfflineLink([
                    for (final l in links)
                      if (offlineLinkFingerprint(l.url) != failedFp) l,
                  ]) ??
                  pickBestOfflineLink(links);
              if (best != null) {
                tasks[ti] = tasks[ti].copyWith(
                  link: best.url, status: MpTaskStatus.waiting,
                  retries: tasks[ti].status == MpTaskStatus.failed
                      ? 0
                      : tasks[ti].retries,
                  message: '磁力已获取，等待提交离线',
                  updatedMs: _now().millisecondsSinceEpoch,
                );
              }
            }
            continue;
          }
          final best = pickBestOfflineLink(links);
          if (best != null &&
              wasSubmitted != null &&
              await wasSubmitted!(offlineLinkFingerprint(best.url))) {
            knownCodes.add(key);
            continue;
          }
          knownCodes.add(key);
          tasks.insert(0, MpAutoTask(
            id: 'mp_${key}_${_now().millisecondsSinceEpoch}',
            code: c.code, title: c.title.isEmpty ? c.code : c.title,
            actress: c.actress, cover: c.cover, link: best?.url ?? '',
            message: best == null ? '磁力站暂无磁力，自动等磁力出现' : '',
            updatedMs: _now().millisecondsSinceEpoch,
          ));
          newTasks++;
        }
        await persist();
      }
      // 本批新建/补链的任务立即提交，不等后面批次查新。
      await submitWaiting();
    }

    if (providers.isEmpty) {
      const msg = '未登录网盘（115/PikPak），磁力已备好，登录后自动离线';
      tasks = [
        for (final t in tasks)
          t.status == MpTaskStatus.waiting && t.link.isNotEmpty
              ? t.copyWith(message: msg, updatedMs: _now().millisecondsSinceEpoch)
              : t,
      ];
      await persist();
      return MpRunResult(newTasks: newTasks, message: msg);
    }

    // 兜底再交一次（本轮交过的不会重复交）。
    await submitWaiting();

    await persist();
    return MpRunResult(
      newTasks: newTasks, submitted: submitted, ingested: ingested,
      failed: failed,
      message: '新任务 $newTasks · 提交 $submitted · 入库 $ingested'
          '${tasks.any((t) => t.status == MpTaskStatus.waiting && t.link.isEmpty) ? ' · 等磁力 ${tasks.where((t) => t.status == MpTaskStatus.waiting && t.link.isEmpty).length}' : ''}',
    );
  }
}

/// 本地账本（SharedPreferences）：订阅+任务+累计提交数。
class MpAutoOfflineStore extends ChangeNotifier {
  MpAutoOfflineStore({Future<SharedPreferences> Function()? prefsLoader})
    : _prefsLoader = prefsLoader ?? SharedPreferences.getInstance;
  static final MpAutoOfflineStore instance = MpAutoOfflineStore();
  static const _kSubs = 'mp_auto_subs_v1';
  static const _kTasks = 'mp_auto_tasks_v1';
  static const _kSubmitted = 'mp_auto_submitted_total_v1';
  static const _kDeleted = 'mp_auto_deleted_keys_v1';
  final Future<SharedPreferences> Function() _prefsLoader;
  List<MpSubscription> subs = [];
  List<MpAutoTask> tasks = [];
  int submittedTotal = 0;

  /// 删除墓碑（番号键/无番号任务的 id）：删掉的离线任务
  /// 不被订阅查新、云端任务拉取复活；重新订阅该番号
  /// 解除。上限 2000 条，超了丢最旧的。
  final Set<String> deletedKeys = {};
  bool _loaded = false;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await _prefsLoader();
      final rawSubs = prefs.getString(_kSubs);
      if (rawSubs != null) {
        subs = [
          for (final e in jsonDecode(rawSubs) as List)
            MpSubscription.fromJson(Map<String, dynamic>.from(e as Map)),
        ];
      }
      final rawTasks = prefs.getString(_kTasks);
      if (rawTasks != null) {
        tasks = [
          for (final e in jsonDecode(rawTasks) as List)
            MpAutoTask.fromJson(Map<String, dynamic>.from(e as Map)),
        ];
      }
      submittedTotal = prefs.getInt(_kSubmitted) ?? 0;
      final rawDeleted = prefs.getString(_kDeleted);
      if (rawDeleted != null) {
        deletedKeys.addAll([
          for (final e in jsonDecode(rawDeleted) as List) '$e',
        ]);
      }
    } catch (_) {}
    // 旧版失败任务文案停在「磁力已获取，等待提交离线」
    // （提交真因被丢弃）：上屏改明说，点重试换磁力再交。
    tasks = [
      for (final t in tasks)
        t.status == MpTaskStatus.failed &&
                t.message.contains('等待提交')
            ? t.copyWith(
                message: '提交失败（旧版未记录原因），点重试换磁力')
            : t,
    ];
    notifyListeners();
  }

  Future<void> save() async {
    try {
      final prefs = await _prefsLoader();
      await prefs.setString(
        _kSubs, jsonEncode([for (final s in subs) s.toJson()]));
      await prefs.setString(_kTasks,
          jsonEncode([for (final t in tasks.take(500)) t.toJson()]));
      await prefs.setInt(_kSubmitted, submittedTotal);
      await prefs.setString(
          _kDeleted, jsonEncode(deletedKeys.toList()));
    } catch (_) {}
    notifyListeners();
  }

  bool isSubscribed(String key) =>
      subs.any((s) => s.key == key && s.enabled);

  /// 该番号任务的代表状态（2026-12-15 用户令已订阅离线
  /// 成功要标记避免重新订阅）：同番号多任务取最靠前一档
  /// 已入库>离线中>等待>失败；无任务回 null。发现卡/详情
  /// 据此打标记，订阅入口据此拦截重复订阅。
  MpTaskStatus? taskStatusForCode(String code) {
    final key = canonicalAvCodeKey(code);
    if (key.isEmpty) return null;
    const rank = {
      MpTaskStatus.failed: 0, MpTaskStatus.waiting: 1,
      MpTaskStatus.offlining: 2, MpTaskStatus.ingested: 3,
    };
    MpTaskStatus? best;
    for (final t in tasks) {
      if (t.codeKey != key) continue;
      if (best == null || rank[t.status]! > rank[best]!) best = t.status;
      if (best == MpTaskStatus.ingested) break;
    }
    return best;
  }

  /// 已离线成功入库：不再接受重复订阅。
  bool isIngestedCode(String code) =>
      taskStatusForCode(code) == MpTaskStatus.ingested;

  Future<void> toggleActress({
    required int personId, required String name,
  }) async {
    await ensureLoaded();
    final key = 'actress:$personId';
    final i = subs.indexWhere((s) => s.key == key);
    if (i >= 0) {
      subs[i] = subs[i].copyWith(enabled: !subs[i].enabled);
    } else {
      subs.insert(0, MpSubscription(
        kind: MpSubKind.actress, key: key, name: name, personId: personId,
        createdMs: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    await save();
  }

  /// 订阅落账即建等待任务（2026-12-15 订阅优化）：旧口径
  /// 只记订阅、任务等查新扫到才建，订阅一大批时任务迟迟
  /// 不出现、等待数对不上；现在订阅完立刻进等待队列，
  /// 查新只负责补磁力。已有同番号任务不重复建。
  void _ensureWaitingTask(String code, {String title = '', String cover = ''}) {
    final key = canonicalAvCodeKey(code);
    if (key.isEmpty || tasks.any((t) => t.codeKey == key)) return;
    tasks.insert(0, MpAutoTask(
      id: 'mp_${key}_${DateTime.now().millisecondsSinceEpoch}',
      code: code, title: title.isEmpty ? code : title, cover: cover,
      message: '已订阅，等待获取磁力自动离线',
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  Future<void> toggleCode(String code, {String title = ''}) async {
    await ensureLoaded();
    final key = 'code:${canonicalAvCodeKey(code)}';
    final i = subs.indexWhere((s) => s.key == key);
    if (i >= 0) {
      // 已入库不再开启订阅（避免重复订阅重复离线）。
      subs[i] = subs[i].copyWith(
          enabled: isIngestedCode(code) ? false : !subs[i].enabled);
    } else {
      subs.insert(0, MpSubscription(
        kind: MpSubKind.code, key: key,
        name: title.isEmpty ? code : title, code: code,
        createdMs: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    if (subs.firstWhere((s) => s.key == key).enabled) {
      // 重新开启订阅=用户改主意，解除删除墓碑。
      deletedKeys.remove(canonicalAvCodeKey(code));
      _ensureWaitingTask(code, title: title);
    }
    await save();
  }

  /// 点卡片/手动订阅番号：确保订阅开启（不翻转误关），并把
  /// 磁力站作品 id/封面/标题刷新进账本供直取磁力。已离线
  /// 成功入库的番号拒绝重复订阅（回 false，顺手关掉残留
  /// 订阅免查新空跑），页面据此明示已入库。
  Future<bool> subscribeCode(
    String code, {String title = '', String movieId = '', String cover = ''}
  ) async {
    await ensureLoaded();
    final key = 'code:${canonicalAvCodeKey(code)}';
    if (isIngestedCode(code)) {
      final i = subs.indexWhere((s) => s.key == key);
      if (i >= 0 && subs[i].enabled) {
        subs[i] = subs[i].copyWith(enabled: false);
        await save();
      }
      return false;
    }
    final i = subs.indexWhere((s) => s.key == key);
    if (i >= 0) {
      subs[i] = subs[i].copyWith(
        enabled: true,
        name: title.isEmpty ? null : title,
        movieId: movieId.isEmpty ? null : movieId,
        cover: cover.isEmpty ? null : cover,
      );
    } else {
      subs.insert(0, MpSubscription(
        kind: MpSubKind.code, key: key,
        name: title.isEmpty ? code : title, code: code,
        movieId: movieId, cover: cover,
        createdMs: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    // 重新订阅=用户改主意，解除删除墓碑再建等待任务。
    deletedKeys.remove(canonicalAvCodeKey(code));
    _ensureWaitingTask(code, title: title, cover: cover);
    await save();
    return true;
  }

  /// 详情页订阅（2026-12-15 用户令卡片进详情获取磁力
  /// 自动离线）：订阅开启的同时把详情已取到的优选磁力
  /// 直接落成等待任务，运行器先交已有磁力、不必再查一
  /// 遍；没取到磁力也订阅，后台查新等磁力出现自动补。
  /// 已入库回 false 不重复落任务。
  Future<bool> subscribeCodeWithMagnet(
    String code, {
    String title = '', String movieId = '', String cover = '',
    String link = '',
  }) async {
    final ok = await subscribeCode(
        code, title: title, movieId: movieId, cover: cover);
    if (!ok) return false;
    if (link.isEmpty) return true;
    final key = canonicalAvCodeKey(code);
    final ti = tasks.indexWhere(
        (t) => t.codeKey == key && t.status == MpTaskStatus.waiting);
    if (ti >= 0) {
      if (tasks[ti].link.isEmpty) {
        tasks[ti] = tasks[ti].copyWith(
          link: link, message: '磁力已获取，等待提交离线',
          updatedMs: DateTime.now().millisecondsSinceEpoch,
        );
        await save();
      }
      return true;
    }
    if (tasks.any((t) => t.codeKey == key)) return true;
    tasks.insert(0, MpAutoTask(
      id: 'mp_${key}_${DateTime.now().millisecondsSinceEpoch}',
      code: code, title: title.isEmpty ? code : title, cover: cover,
      link: link, message: '磁力已获取，等待提交离线',
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    ));
    await save();
    return true;
  }

  Future<void> retryTask(String id) async {
    await ensureLoaded();
    tasks = [
      for (final t in tasks)
        if (t.id != id)
          t
        else if (t.link.isNotEmpty &&
            subs.any((s) =>
                s.enabled &&
                s.kind == MpSubKind.code &&
                canonicalAvCodeKey(s.code) == t.codeKey))
          // 有订阅的手动重试换一条磁力：旧口径原链重交，
          // 死链/被拒的链点多少次重试都还是失败。清链记
          // failedLink，查新补链时避开这条。
          t.copyWith(
            status: MpTaskStatus.waiting, retries: 0, link: '',
            failedLink: t.link, message: '等待换一条磁力重试',
          )
        else
          t.copyWith(
              status: MpTaskStatus.waiting, retries: 0, message: '等待重试'),
    ];
    await save();
  }

  void _tombstone(Iterable<MpAutoTask> removed) {
    for (final t in removed) {
      deletedKeys.add(t.codeKey.isNotEmpty ? t.codeKey : t.id);
      // 对应番号订阅一并关闭：只删任务不关订阅，下一轮
      // 查新立刻把任务建回来，删了等于没删。
      if (t.codeKey.isEmpty) continue;
      for (var i = 0; i < subs.length; i++) {
        if (subs[i].kind == MpSubKind.code &&
            canonicalAvCodeKey(subs[i].code) == t.codeKey &&
            subs[i].enabled) {
          subs[i] = subs[i].copyWith(enabled: false);
        }
      }
    }
    while (deletedKeys.length > 2000) {
      deletedKeys.remove(deletedKeys.first);
    }
  }

  /// 删除一条离线任务（2026-12-15 用户令添加删除离线）：
  /// 同番号的重复行（已入库+旧失败等）一并删，不然标记
  /// 还在、删了像没删；对应番号订阅关闭并记墓碑防复活，
  /// 重新订阅可再离线。只删本地账本，网盘已入库文件不
  /// 动；115 远端任务由页面先行尝试删除。回删掉的任务。
  Future<List<MpAutoTask>> deleteTask(String id) async {
    await ensureLoaded();
    final target = tasks.where((t) => t.id == id).firstOrNull;
    if (target == null) return const [];
    final removed = [
      for (final t in tasks)
        if (target.codeKey.isNotEmpty
            ? t.codeKey == target.codeKey
            : t.id == id)
          t,
    ];
    final removedIds = {for (final t in removed) t.id};
    tasks = [for (final t in tasks) if (!removedIds.contains(t.id)) t];
    _tombstone(removed);
    await save();
    return removed;
  }

  /// 清空一类离线任务（status 为 null 清全部）：失败/
  /// 等待攒了一堆时一键清，口径同 [deleteTask]。
  Future<List<MpAutoTask>> deleteTasks({MpTaskStatus? status}) async {
    await ensureLoaded();
    final removed = [
      for (final t in tasks)
        if (status == null || t.status == status) t,
    ];
    if (removed.isEmpty) return const [];
    final removedIds = {for (final t in removed) t.id};
    tasks = [for (final t in tasks) if (!removedIds.contains(t.id)) t];
    _tombstone(removed);
    await save();
    return removed;
  }

  /// 删除一条订阅（任务保留，要删任务去任务列表删）。
  Future<bool> deleteSubscription(String key) async {
    await ensureLoaded();
    final before = subs.length;
    subs = [for (final s in subs) if (s.key != key) s];
    if (subs.length == before) return false;
    await save();
    return true;
  }
}

/// 详情页一条磁力（带来源标注，页面照来源显示）。
typedef MpMagnetEntry = ({
  String source, String name, String url, String sizeLabel,
});

/// 生产服务：接引擎/演员库/刮削/云端任务，后台定时跑。
class MpAutoOfflineService {
  MpAutoOfflineService._();
  static final MpAutoOfflineService instance = MpAutoOfflineService._();
  Timer? _timer;
  Timer? _retryTimer;
  bool _running = false;
  bool _rerunQueued = false;
  String lastMessage = '';

  void startBackground() {
    _timer ??= Timer.periodic(
      const Duration(minutes: 30), (_) => unawaited(runOnce()));
    unawaited(runOnce());
  }

  /// 一轮跑完还有等待任务：短周期排下一轮（已有磁力 5
  /// 分钟、等磁力 15 分钟），不等 30 分钟定时；没登录网
  /// 盘时放宽到 15 分钟免空跑查新。
  void _scheduleWaitingRetry() {
    _retryTimer?.cancel();
    var delay = mpWaitingRetryDelay(MpAutoOfflineStore.instance.tasks);
    if (delay == null) return;
    if (lastMessage.contains('未登录网盘') &&
        delay < const Duration(minutes: 15)) {
      delay = const Duration(minutes: 15);
    }
    _retryTimer = Timer(delay, () => unawaited(runOnce()));
  }

  /// 取磁力：本地库与在线站并行竞速、任一源先出磁力即用，
  /// 单源超时封顶不拖全链（129 实报：旧链逐源串行——JavDB
  /// 直取等满超时→本地→JavDB 重搜→磁力站 60 秒，单号几
  /// 分钟、13 个订阅串行一轮跑不完，提交永远 0）。
  Future<List<String>> _magnetsForCode(
    String code, {String movieId = ''}
  ) async {
    Future<List<String>> guard(
      Future<List<String>> f, int seconds,
    ) async {
      try {
        return await f.timeout(Duration(seconds: seconds));
      } catch (_) {
        return const [];
      }
    }

    // 本地两路（导入磁力+女优库播放线）快，先并行取。
    final local = await Future.wait([
      guard(MagnetImportStore.instance.magnetUrlsForCode(code), 10),
      guard(() async {
        final service = FilmLibraryService(
          database: SqfliteActressDatabase.instance);
        final out = <String>{};
        for (final e in await service.entriesForCode(code)) {
          out.addAll(extractOfflineLinks(e.vodPlayUrl));
        }
        return out.toList();
      }(), 10),
    ]);
    final localHits = {for (final l in local) ...l};
    if (localHits.isNotEmpty) return localHits.toList();

    // 在线多源并行竞速：JavDB 接口直取（卡片订阅带作品
    // id）/ JavDB 网页详情磁力 / 在线磁力站（LTXlib/JavPK/
    // 1wk），谁先出磁力用谁；全空才 JavDB 按番号重搜兜底。
    final racers = <Future<List<String>>>[
      if (movieId.isNotEmpty)
        guard(() async {
          return [
            for (final m in await JavdbApiClient().movieMagnets(movieId))
              m.url,
          ];
        }(), 20),
      if (movieId.isNotEmpty) guard(_javdbWebMagnets(movieId), 20),
      guard(() async {
        return [
          for (final hit in await MagnetWebClient().searchAll(code))
            hit.link.url,
        ];
      }(), 30),
    ];
    final first = await _firstNonEmpty(racers);
    if (first.isNotEmpty) return first;

    if (movieId.isEmpty) {
      // 无作品 id（手动订阅番号）：JavDB 按番号搜作品取磁力，
      // 同番号多条逐条试，第一条没磁力不放弃后面。
      return guard(() async {
        final client = JavdbApiClient();
        final out = <String>{};
        for (final movie in await client.searchMovies(code)) {
          if (canonicalAvCodeKey(movie.number) !=
              canonicalAvCodeKey(code)) {
            continue;
          }
          for (final m in await client.movieMagnets(movie.id)) {
            out.add(m.url);
          }
          if (out.isNotEmpty) break;
        }
        return out.toList();
      }(), 30);
    }
    return const [];
  }

  /// 并行竞速取第一份非空结果；全空/全失败回空。
  static Future<List<String>> _firstNonEmpty(
    List<Future<List<String>>> futures,
  ) {
    if (futures.isEmpty) return Future.value(const []);
    final completer = Completer<List<String>>();
    var remaining = futures.length;
    for (final f in futures) {
      f.then((v) {
        if (completer.isCompleted) return;
        if (v.isNotEmpty) {
          completer.complete(v);
        } else if (--remaining == 0) {
          completer.complete(const []);
        }
      }, onError: (_) {
        if (!completer.isCompleted && --remaining == 0) {
          completer.complete(const []);
        }
      });
    }
    return completer.future;
  }

  /// JavDB 网页详情磁力：接口磁力要令牌、内置账号已被封
  /// 时的另一路——镜像站作品页 HTML 里的 magnet 明文提取
  /// （&amp; 转义还原、哈希验真），拿不到回空不编造。
  Future<List<String>> _javdbWebMagnets(String movieId) async {
    final out = <String>{};
    for (final mirror in javdbWebMirrors) {
      try {
        final html = await ContentHttp()
            .get(
              '$mirror/v/${Uri.encodeComponent(movieId)}',
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                    'AppleWebKit/537.36 (KHTML, like Gecko) '
                    'Chrome/126.0 Safari/537.36',
                'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
              },
            )
            .timeout(const Duration(seconds: 12));
        for (final m in RegExp(r'magnet:\?xt=urn:btih:[^\s"<>\\]+')
            .allMatches(html.replaceAll('&amp;', '&'))) {
          final url = m.group(0)!;
          if (pan115InfoHashOf(url).isNotEmpty) out.add(url);
        }
        if (out.isNotEmpty) break;
      } catch (_) {}
    }
    return out.toList();
  }

  /// 详情页取磁力（2026-12-15 用户令）：本地库 + JavDB
  /// 接口/网页（有作品 id 时）+ 在线磁力站 LTXlib/JavPK/
  /// 1wk 全并行、按 infohash 合并去重、带来源标注回页面
  /// 显示；单源超时封顶、失败只丢该源。订阅时优选一条
  /// 落任务自动离线（见 store.subscribeCodeWithMagnet）。
  Future<List<MpMagnetEntry>> magnetsForDiscover(
    String code, {String movieId = ''}
  ) async {
    Future<List<MpMagnetEntry>> guard(
      Future<List<MpMagnetEntry>> Function() run, int seconds,
    ) async {
      try {
        return await run().timeout(Duration(seconds: seconds));
      } catch (_) {
        return const [];
      }
    }

    final perSource = await Future.wait([
      guard(() async => [
            for (final u
                in await MagnetImportStore.instance.magnetUrlsForCode(code))
              (source: '本地库', name: code, url: u, sizeLabel: ''),
          ], 10),
      guard(() async {
        final service =
            FilmLibraryService(database: SqfliteActressDatabase.instance);
        final out = <MpMagnetEntry>[];
        for (final e in await service.entriesForCode(code)) {
          for (final u in extractOfflineLinks(e.vodPlayUrl)) {
            out.add((source: '本地库',
                name: ed2kFileNameOf(u).isNotEmpty
                    ? ed2kFileNameOf(u) : code,
                url: u, sizeLabel: ''));
          }
        }
        return out;
      }, 10),
      if (movieId.isNotEmpty)
        guard(() async => [
              for (final m in await JavdbApiClient().movieMagnets(movieId))
                (source: 'JavDB', name: m.name, url: m.url,
                    sizeLabel: m.sizeLabel),
            ], 20),
      if (movieId.isNotEmpty)
        guard(() async => [
              for (final u in await _javdbWebMagnets(movieId))
                (source: 'JavDB', name: code, url: u, sizeLabel: ''),
            ], 20),
      guard(() async => [
            for (final hit in await MagnetWebClient().searchAll(code))
              (source: hit.sourceLabel, name: hit.link.name,
                  url: hit.link.url, sizeLabel: hit.link.sizeLabel),
          ], 35),
    ]);
    final seen = <String>{};
    return [
      for (final list in perSource)
        for (final e in list)
          if ((pan115InfoHashOf(e.url).isNotEmpty ||
                  ed2kHashOf(e.url).isNotEmpty) &&
              seen.add(offlineLinkFingerprint(e.url)))
            e,
    ];
  }

  Future<MpRunResult> runOnce() async {
    if (_running) {
      // 连点订阅多张卡：本轮快照没带上新订阅，排一轮补跑，
      // 不许把后点的订阅吞掉等 30 分钟定时。
      _rerunQueued = true;
      return const MpRunResult(message: '自动化离线正在跑');
    }
    _running = true;
    try {
      final store = MpAutoOfflineStore.instance;
      await store.ensureLoaded();
      // 云端任务（段德收磁力/面板/RSS/番号/同步）拉下来并入。
      final extra = await _pullCloudTasks();
      // 轮询列表本轮只拉一次：旧口径每个离线中任务都重拉
      // 一遍 115/PikPak 任务列表，任务一多轮询本身就拖长
      // 整轮、等待队列跟着堵。
      Future<List<Pan115OfflineTask>>? pan115TasksFuture;
      Future<List<PikPakOfflineTask>>? pikPakTasksFuture;
      final engine = MpAutoOfflineEngine(
        loadState: () async => (
          subs: store.subs, tasks: store.tasks,
          submittedTotal: store.submittedTotal,
        ),
        saveState: (subs, tasks, total) async {
          // 运行中途用户删了任务/订阅：引擎快照落盘不许把
          // 删掉的复活——任务按墓碑过滤，订阅只留账本现存
          // 的且开关以账本现值为准。
          final liveSubs = {for (final s in store.subs) s.key: s};
          final engineSubKeys = {for (final s in subs) s.key};
          store.subs = [
            for (final s in subs)
              if (liveSubs.containsKey(s.key))
                s.copyWith(enabled: liveSubs[s.key]!.enabled),
            // 运行中途新订的订阅快照里没有，保留不吞。
            for (final s in store.subs)
              if (!engineSubKeys.contains(s.key)) s,
          ];
          bool deleted(MpAutoTask t) =>
              store.deletedKeys.contains(t.id) ||
              (t.codeKey.isNotEmpty &&
                  store.deletedKeys.contains(t.codeKey));
          final engineTaskIds = {for (final t in tasks) t.id};
          store.tasks = [
            for (final t in tasks)
              if (!deleted(t)) t,
            // 运行中途订阅新建的等待任务快照里没有，保留。
            for (final t in store.tasks)
              if (!engineTaskIds.contains(t.id) && !deleted(t)) t,
          ];
          store.submittedTotal = total;
          await store.save();
        },
        loggedProviders: () async {
          final e = await CloudDriveFactory.engine();
          return [
            if (e.pan115LoggedIn) 'pan115',
            if (e.pikPakLoggedIn) 'pikpak',
          ];
        },
        candidatesFor: (sub) async {
          if (sub.kind == MpSubKind.code) {
            // 番号订阅恒产候选：磁力还没出也建等待任务，
            // 后台每轮按磁力站作品 id 直取、出现自动离线。
            final links =
                await _magnetsForCode(sub.code, movieId: sub.movieId);
            return [(code: sub.code, title: sub.name, actress: '',
                cover: sub.cover, links: links)];
          }
          final works = await SqfliteActressDatabase.instance
              .worksForPerson(sub.personId, offset: 0, limit: 60);
          final out = <MpCandidate>[];
          for (final w in works) {
            final code = w.codeDisplay.isNotEmpty ? w.codeDisplay : w.codeKey;
            if (code.isEmpty) continue;
            if (store.tasks.any(
                (t) => t.codeKey == canonicalAvCodeKey(code))) {
              continue;
            }
            final links = await _magnetsForCode(code);
            if (links.isEmpty) continue;
            out.add((code: code, title: w.displayTitle, actress: sub.name,
                cover: w.coverUrl, links: links));
          }
          return out;
        },
        submit: (provider, link, title) async {
          final e = await CloudDriveFactory.engine();
          if (provider == 'pan115') {
            final client = e.pan115OfflineClient();
            if (client == null) {
              throw CloudDriveException('115未登录或登录已失效，请重新登录115');
            }
            final r = await client.submitOffline(link);
            // 失败原因抛给引擎上屏/分类（额度并发类不烧重
            // 试），不再只回一个 false 把真因吞掉。
            if (!r.ok) {
              throw CloudDriveException(
                  r.message.isEmpty ? '115拒绝提交，未给原因' : r.message);
            }
            return true;
          }
          await e.submitPikPakOffline(link, name: title);
          return true;
        },
        pollDone: (task) async {
          final e = await CloudDriveFactory.engine();
          if (task.provider == 'pikpak') {
            pikPakTasksFuture ??= e.pikPakOfflineTasks();
            final hits = [
              for (final t in await pikPakTasksFuture!)
                if (pan115ExtractCode(t.name) != null &&
                    canonicalAvCodeKey(pan115ExtractCode(t.name)!) ==
                        task.codeKey)
                  t,
            ];
            if (hits.isEmpty) return 'unknown';
            // 同番号多条（旧失败+新任务）：完成>进行中>失败，
            // 不许旧失败行把新任务判死。
            if (hits.any((t) => t.phase.contains('COMPLETE'))) {
              return 'done';
            }
            if (hits.any((t) => !t.phase.contains('ERROR'))) {
              return 'running';
            }
            final msg = hits.first.message.trim();
            return msg.isEmpty ? 'failed' : 'failed:$msg';
          }
          final client = e.pan115OfflineClient();
          if (client == null) return 'unknown';
          final hash = pan115InfoHashOf(task.link).isNotEmpty
              ? pan115InfoHashOf(task.link)
              : ed2kHashOf(task.link);
          pan115TasksFuture ??= client.listAllTasks();
          final all = await pan115TasksFuture!;
          // 有哈希只认哈希精确命中：旧口径哈希或番号任一命
          // 中就认，同番号旧失败任务排前面时新任务一轮询就
          // 被判失败、换链重交再被旧行判死，循环烧光重试。
          // 没哈希（直链等）才退回番号匹配。同档多条完成>
          // 进行中>失败。
          final hits = hash.isNotEmpty
              ? [for (final t in all) if (t.infoHash == hash) t]
              : [
                  for (final t in all)
                    if (pan115ExtractCode(t.name) != null &&
                        canonicalAvCodeKey(pan115ExtractCode(t.name)!) ==
                            task.codeKey)
                      t,
                ];
          if (hits.isNotEmpty) {
            if (hits.any((t) => t.done)) return 'done';
            if (hits.any((t) => !t.failed)) return 'running';
            final msg = hits.first.message.trim();
            return msg.isEmpty ? 'failed' : 'failed:$msg';
          }
          // 任务列表没有但盘里已有成品：算完成。刚提交的任
          // 务列表还没刷出来属正常，不逐个搜盘（搜盘贵）；
          // 提交已久还不在列表（被顶出第一页）才搜盘兜底。
          if (task.code.isNotEmpty &&
              DateTime.now().millisecondsSinceEpoch - task.updatedMs >
                  const Duration(minutes: 5).inMilliseconds) {
            final files = await e.searchPan115Files(task.code);
            if (pan115FileForCode(files, task.code) != null) return 'done';
          }
          return 'unknown';
        },
        cleanAds: (task) async {
          if (task.code.isEmpty) return 0;
          final e = await CloudDriveFactory.engine();
          final provider = task.provider.isEmpty ? 'pan115' : task.provider;
          var cleaned = 0;
          final files = await e.searchDriveFiles(provider, task.code);
          for (final f in files) {
            if (!mpIsAdGarbage(f)) continue;
            try {
              await e.deleteDriveFile(provider, f);
              cleaned++;
            } catch (_) {}
          }
          return cleaned;
        },
        ingest: (task) async {
          // 智能分类+STRM：触发网盘刮削重扫（既有链分类归档/
          // strm 虚拟库）；TG 群通知走刮削通知收集器同路。
          try {
            final queue = await PanScrapeAutoBootstrap.start();
            queue.requestRescrape();
          } catch (_) {}
          // 磁力离线成功即入库成功发群通知（2026-12-14
          // 20:29 用户令，与刮削路同收集器同番号合并去重，
          // 随后刮削补齐年份/标签/时长/大小不重复发）。
          await PanScrapeTgNotify.instance.offer(PanScrapeNotifyItem(
            itemKey: 'mp:${task.id}',
            title: task.title, code: task.code,
            actresses: task.actress.isEmpty ? const [] : [task.actress],
            cover: task.cover,
            panName: panNotifyPanName(
                task.provider.isEmpty ? 'pan115' : task.provider),
            subtitles: panNotifySubtitles(task.title),
          ));
          if (task.cloudId.isNotEmpty) {
            await TgGroupAuth.instance.mpTaskReport(
                task.cloudId, 'done', task.message);
          }
        },
        wasSubmitted: SubmittedOfflineLinks.contains,
        markSubmitted: SubmittedOfflineLinks.add,
        deletedKeys: () => store.deletedKeys,
      );
      // 番号/同步云端任务先补链/执行同步，再进编排。
      final prepared = await _prepareExtra(extra);
      final result = await engine.runOnce(extraTasks: prepared);
      // 云端任务提交/失败回报服务端（私发通知）。
      for (final t in store.tasks) {
        if (t.cloudId.isEmpty) continue;
        if (t.status == MpTaskStatus.offlining) {
          await TgGroupAuth.instance
              .mpTaskReport(t.cloudId, 'submitted', t.message);
        } else if (t.status == MpTaskStatus.failed) {
          await TgGroupAuth.instance
              .mpTaskReport(t.cloudId, 'failed', t.message);
        }
      }
      lastMessage = result.message;
      if (!_rerunQueued) _scheduleWaitingRetry();
      return result;
    } finally {
      _running = false;
      if (_rerunQueued) {
        _rerunQueued = false;
        unawaited(runOnce());
      }
    }
  }

  /// 删除任务时一并删网盘远端离线任务：115 有 task_del
  /// 接口（只删任务记录、不删已下载文件），按磁力
  /// infohash 删；PikPak/没提交过的没有远端可删回 null，
  /// 页面据此如实提示，不假装远端已删。
  Future<bool?> deleteRemoteTask(MpAutoTask task) async {
    if (task.provider != 'pan115') return null;
    final hash = pan115InfoHashOf(task.link);
    if (hash.isEmpty) return null;
    try {
      final e = await CloudDriveFactory.engine();
      final client = e.pan115OfflineClient();
      if (client == null) return false;
      return await client.deleteTask(hash);
    } catch (_) {
      return false;
    }
  }

  Future<List<MpAutoTask>> _pullCloudTasks() async {
    try {
      final rows = await TgGroupAuth.instance.mpPendingTasks();
      return [
        for (final r in rows)
          MpAutoTask(
            id: 'cloud_${r['id']}',
            code: '${r['code'] ?? ''}'.isNotEmpty
                ? '${r['code']}'
                : (pan115ExtractCode(
                        ed2kFileNameOf('${r['link'] ?? ''}')) ??
                    ''),
            title: '${r['title'] ?? ''}'.isNotEmpty
                ? '${r['title']}'
                : (ed2kFileNameOf('${r['link'] ?? ''}').isNotEmpty
                    ? ed2kFileNameOf('${r['link'] ?? ''}')
                    : '未命名资源'),
            link: '${r['link'] ?? ''}',
            source: '${r['from'] ?? 'bot'}',
            cloudId: '${r['id'] ?? ''}',
            message: r['kind'] == 'sync'
                ? '目录同步：重扫刮削生成 STRM（不删文件）'
                : '',
            updatedMs: DateTime.now().millisecondsSinceEpoch,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<List<MpAutoTask>> _prepareExtra(List<MpAutoTask> extra) async {
    final out = <MpAutoTask>[];
    for (final t in extra) {
      if (t.message.startsWith('目录同步')) {
        // 目录同步（非破坏版）：重扫网盘刮削+STRM 虚拟库，
        // 不删目标目录（原版 /sync 会删，这里不照搬危险口径）。
        try {
          final queue = await PanScrapeAutoBootstrap.start();
          queue.requestRescrape();
        } catch (_) {}
        out.add(t.copyWith(
          status: MpTaskStatus.ingested, message: '目录同步已触发刮削+STRM'));
        if (t.cloudId.isNotEmpty) {
          await TgGroupAuth.instance
              .mpTaskReport(t.cloudId, 'done', '目录同步已触发');
        }
        continue;
      }
      if (t.link.isEmpty && t.code.isNotEmpty) {
        // 番号下载：库内+磁力站补磁力再离线。
        final links = await _magnetsForCode(t.code);
        final best = pickBestOfflineLink([
          for (final l in links) (name: t.title, url: l),
        ]);
        out.add(best == null
            ? t.copyWith(
                status: MpTaskStatus.failed, message: '番号没找到磁力')
            : t.copyWith(link: best.url));
        continue;
      }
      out.add(t);
    }
    return out;
  }
}
