import 'dart:async';

import 'package:flutter/material.dart';

import '../../pages/system_tts_settings_page.dart';
import '../../services/audio_floating_routes.dart';
import '../../services/system_tts.dart';

class SystemTtsPlaybackPage extends StatefulWidget {
  const SystemTtsPlaybackPage({
    super.key,
    required this.session,
    required this.onClose,
    this.onRestart,
  });
  final SystemTtsPlayback session;
  final void Function(SystemTtsPlayback session) onClose;

  /// 会话已关闭时按原书重新起一个朗读会话，返回新会话供本页换绑；
  /// 没有它时已关闭页只能退出（旧调用方口径）。
  final Future<SystemTtsPlayback?> Function()? onRestart;

  @override
  State<SystemTtsPlaybackPage> createState() => _SystemTtsPlaybackPageState();
}

class _SystemTtsPlaybackPageState extends State<SystemTtsPlaybackPage> {
  late SystemTtsPlayback _session = widget.session;
  bool _restarting = false;

  Future<void> _restart() async {
    final onRestart = widget.onRestart;
    if (onRestart == null || _restarting) return;
    setState(() => _restarting = true);
    try {
      final next = await onRestart();
      if (!mounted || next == null) return;
      setState(() => _session = next);
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The TTS counterpart of AudioPlayActivity hides the capsule.
    AudioFloatingRouteScope.configure(context, hidden: true);
    final session = _session;
    return Scaffold(
      appBar: AppBar(
        title: const Text('系统朗读'),
        actions: [
          IconButton(
            tooltip: '朗读设置',
            icon: const Icon(Icons.settings_voice),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const SystemTtsSettingsPage()),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              session.book.title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 16),
            Text(session.chapter.title),
            const SizedBox(height: 24),
            LinearProgressIndicator(
              value: session.loading ? null : session.progress,
            ),
            const SizedBox(height: 12),
            Text(
              session.closed
                  ? '朗读已关闭'
                  : session.error ??
                        (session.loading
                            ? '正在准备朗读…'
                            : session.completed
                            ? '全书朗读完毕'
                            : '本章 ${(session.progress * 100).round()}%'),
            ),
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 24,
              children: [
                IconButton(
                  tooltip: '上一章',
                  icon: const Icon(Icons.skip_previous),
                  onPressed: session.closed || session.index == 0
                      ? null
                      : () => unawaited(session.openChapter(session.index - 1)),
                ),
                FilledButton.icon(
                  onPressed: session.closed
                      ? (widget.onRestart == null || _restarting
                            ? null
                            : () => unawaited(_restart()))
                      : () => unawaited(session.toggle()),
                  icon: Icon(
                    session.closed
                        ? Icons.restart_alt
                        : session.wantPlay
                        ? Icons.pause
                        : Icons.play_arrow,
                  ),
                  label: Text(
                    session.closed
                        ? '重新朗读'
                        : session.wantPlay
                        ? '暂停'
                        : session.error != null
                        ? '重试'
                        : '继续',
                  ),
                ),
                IconButton(
                  tooltip: '下一章',
                  icon: const Icon(Icons.skip_next),
                  onPressed:
                      session.closed ||
                          session.index + 1 >= session.book.chapters.length
                      ? null
                      : () => unawaited(session.openChapter(session.index + 1)),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Text(
              '返回阅读页或浏览其他页面可继续听。自动朗读下一章，受“后台播放”设置控制。续读位置保留在当前会话内；关闭朗读或重启应用后，从阅读页重新开始。',
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () {
                widget.onClose(session);
                Navigator.of(context).pop();
              },
              child: const Text('关闭朗读'),
            ),
          ],
        ),
      ),
    );
  }
}
