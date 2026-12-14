/// 网盘刮削新入库 TG 群通知收集器（2026-12-14 用户令
/// 「网盘+刮削这个功能能不能做 tg 机器人通知入库」
/// 「发群里」）。
///
/// 口径：
/// - 只报真新入库：队列刮成且非缓存命中才喂进来；同一
///   条目（itemKey）报过落盘记账，重刮/重开不重复报；
/// - 批量合并防刷屏：攒批窗口内新入库攒成一条汇总发
///   群（单部带封面图、多部清单汇总，服务端组装）；
/// - 设置开关默认开可关（PanScrapeSettings.tgNotifyGroup，
///   喂入时由队列按当前设置判）；未绑定 TG 身份服务端
///   验凭证不过不发，壳侧无凭证直接不发；
/// - 发送失败不重试刷屏、不挡刮削：本批丢弃但不记账，
///   下次同条目真刮成还会再报。
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../auth/tg_group_auth.dart';

/// 一条待报入库作品。
class PanScrapeNotifyItem {
  const PanScrapeNotifyItem({
    required this.itemKey,
    required this.title,
    this.code = '',
    this.actresses = const [],
    this.cover = '',
    this.panName = '',
  });

  final String itemKey;
  final String title;
  final String code;
  final List<String> actresses;
  final String cover;
  final String panName;

  Map<String, dynamic> toJson() => {
    'title': title,
    if (code.isNotEmpty) 'code': code,
    if (actresses.isNotEmpty) 'actresses': actresses,
    if (cover.isNotEmpty) 'cover': cover,
    if (panName.isNotEmpty) 'pan': panName,
  };
}

/// 发送口（测试注入点）：回 true＝服务端已发群。
typedef PanScrapeNotifySender =
    Future<bool> Function(List<PanScrapeNotifyItem> items);

class PanScrapeTgNotify {
  PanScrapeTgNotify({
    PanScrapeNotifySender? sender,
    this.window = const Duration(seconds: 90),
    this.maxBatch = 20,
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _sender = sender ?? _defaultSender,
       _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static final PanScrapeTgNotify instance = PanScrapeTgNotify();

  static const String _kNotified = 'pan_scrape_tg_notified_v1';
  static const int _notifiedCap = 3000;

  final PanScrapeNotifySender _sender;
  final Future<SharedPreferences> Function() _prefsProvider;

  /// 攒批窗口：窗口内新入库合并一条；满 [maxBatch] 立即发。
  final Duration window;
  final int maxBatch;

  final _pending = <String, PanScrapeNotifyItem>{};
  Timer? _timer;
  bool _flushing = false;
  Set<String>? _notified;

  static Future<bool> _defaultSender(List<PanScrapeNotifyItem> items) =>
      TgGroupAuth.instance.notifyScrapeIngest([
        for (final item in items) item.toJson(),
      ]);

  Future<Set<String>> _loadNotified() async {
    final cached = _notified;
    if (cached != null) return cached;
    var set = <String>{};
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(_kNotified);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          set = {for (final e in decoded) e.toString()};
        }
      }
    } catch (_) {
      // 账本读不到按空账走：最多多报一次，不挡刮削。
    }
    return _notified = set;
  }

  Future<void> _saveNotified() async {
    try {
      final prefs = await _prefsProvider();
      var list = (_notified ?? const <String>{}).toList();
      if (list.length > _notifiedCap) {
        list = list.sublist(list.length - _notifiedCap);
        _notified = list.toSet();
      }
      await prefs.setString(_kNotified, jsonEncode(list));
    } catch (_) {}
  }

  /// 喂一条新入库（队列刮成后调）。已报过/已在攒批里
  /// 直接丢；攒满一批立即发，否则窗口到点发。
  Future<void> offer(PanScrapeNotifyItem item) async {
    if (item.title.trim().isEmpty && item.code.trim().isEmpty) return;
    final notified = await _loadNotified();
    if (notified.contains(item.itemKey)) return;
    if (_pending.containsKey(item.itemKey)) return;
    _pending[item.itemKey] = item;
    if (_pending.length >= maxBatch) {
      await flush();
      return;
    }
    _timer ??= Timer(window, () => unawaited(flush()));
  }

  /// 发掉攒批（窗口到点/攒满/测试直调）。发送成功才记账。
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_flushing || _pending.isEmpty) return;
    _flushing = true;
    final batch = _pending.values.take(maxBatch).toList();
    for (final item in batch) {
      _pending.remove(item.itemKey);
    }
    try {
      final ok = await _sender(batch);
      if (ok) {
        final notified = await _loadNotified();
        notified.addAll(batch.map((e) => e.itemKey));
        await _saveNotified();
      }
    } catch (_) {
      // 发失败不记账、不重试刷屏。
    } finally {
      _flushing = false;
      if (_pending.isNotEmpty) {
        _timer ??= Timer(window, () => unawaited(flush()));
      }
    }
  }
}

/// 网盘显示名（与详情线路标注同口径，显具体网盘名）。
String panNotifyPanName(String providerId) => switch (providerId) {
  'pan115' => '115网盘',
  'pikpak' => 'PikPak网盘',
  'guangya' => '光鸭云盘',
  'telegram' => 'TG网盘',
  'quark' => '夸克网盘',
  'baidu' => '百度网盘',
  'aliyun' => '阿里云盘',
  'yun139' => '移动云盘',
  _ => '网盘',
};
