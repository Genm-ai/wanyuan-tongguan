/// 网盘刮削前台服务桥（12.88 后台刮削批）：刮削开关打开且
/// 队列在跑时，常驻一条「网盘刮削中」通知保活进程，用户退
/// 后台/从最近任务划掉也不中断；撞限流退避等待期间也
/// 保活不撤（到点自动续跑靠进程活着）；刮完或关开关时撤掉。全部调用 fail-soft，通道缺失不反噬刮削。
library;

import 'package:flutter/services.dart';

abstract class PanScrapeForegroundBridge {
  Future<void> start(String text);
  Future<void> update(String text, double fraction);
  Future<void> stop({required bool success, required String text});
}

class MethodChannelPanScrapeForegroundBridge
    implements PanScrapeForegroundBridge {
  MethodChannelPanScrapeForegroundBridge({
    Future<dynamic> Function(String method, Map<String, dynamic> args)?
    invoke,
    DateTime Function()? now,
  }) : _invoke = invoke ?? _channelInvoke,
       _now = now ?? DateTime.now;

  static const channelName = 'fqapp/pan_scrape_foreground';
  static const _channel = MethodChannel(channelName);

  static Future<dynamic> _channelInvoke(
    String method,
    Map<String, dynamic> args,
  ) => _channel.invokeMethod<dynamic>(method, args);

  final Future<dynamic> Function(String method, Map<String, dynamic> args)
  _invoke;
  final DateTime Function() _now;
  DateTime? _lastUpdateAt;
  double _lastFraction = -1;

  @override
  Future<void> start(String text) async {
    _lastUpdateAt = null;
    _lastFraction = -1;
    try {
      await _invoke('start', {'text': text});
    } catch (_) {}
  }

  @override
  Future<void> update(String text, double fraction) async {
    final now = _now();
    final last = _lastUpdateAt;
    final dueByTime =
        last == null || now.difference(last) >= const Duration(seconds: 2);
    final dueByProgress = (fraction - _lastFraction).abs() >= 0.02;
    if (!dueByTime && !dueByProgress) return;
    _lastUpdateAt = now;
    _lastFraction = fraction;
    try {
      await _invoke('update', {'text': text, 'fraction': fraction});
    } catch (_) {}
  }

  @override
  Future<void> stop({required bool success, required String text}) async {
    try {
      await _invoke('stop', {'success': success, 'text': text});
    } catch (_) {}
  }
}

class NoopPanScrapeForegroundBridge implements PanScrapeForegroundBridge {
  @override
  Future<void> start(String text) async {}
  @override
  Future<void> update(String text, double fraction) async {}
  @override
  Future<void> stop({required bool success, required String text}) async {}
}
