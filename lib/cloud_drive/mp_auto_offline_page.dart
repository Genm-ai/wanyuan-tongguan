/// 自动化离线控制台（网盘页签子页，2026-12-14 用户令
/// 「做到那个页签里」）：订阅/任务/重试都在这里；网盘
/// 多媒体播放首页保留不动，本页只是新增入口。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../actress/actress_models.dart' show canonicalAvCodeKey;
import '../actress/javdb_api.dart';
import 'mp_auto_offline.dart';

/// 发现列表取数（生产 JavDB 最新作品，测试注入假件）。
typedef MpDiscoverLoader = Future<List<JavdbMovie>> Function();

class MpAutoOfflinePage extends StatefulWidget {
  const MpAutoOfflinePage({super.key, this.discoverLoader});
  final MpDiscoverLoader? discoverLoader;
  @override
  State<MpAutoOfflinePage> createState() => _MpAutoOfflinePageState();
}

class _MpAutoOfflinePageState extends State<MpAutoOfflinePage> {
  final _store = MpAutoOfflineStore.instance;
  var _running = false;
  String _note = '';
  // MP 网站版式：左边分类栏选类，右边视频/任务列表。
  String _category = '发现';
  List<JavdbMovie> _discover = const [];
  bool _discoverLoading = true;
  String _discoverError = '';

  @override
  void initState() {
    super.initState();
    unawaited(_store.ensureLoaded());
    unawaited(_loadDiscover());
  }

  Future<void> _loadDiscover() async {
    setState(() { _discoverLoading = true; _discoverError = ''; });
    try {
      final loader = widget.discoverLoader ??
          () => JavdbApiClient().latestMovies();
      final movies = await loader();
      if (!mounted) return;
      setState(() {
        _discover = [for (final m in movies) if (m.number.isNotEmpty) m];
        _discoverLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _discoverLoading = false;
        _discoverError = '网站视频列表加载失败，点重试';
      });
    }
  }

  Future<void> _run() async {
    setState(() => _running = true);
    final r = await MpAutoOfflineService.instance.runOnce();
    if (!mounted) return;
    setState(() {
      _running = false;
      _note = r.message;
    });
  }

  Future<void> _addCode() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('订阅番号'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: '如 SONE-351'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('订阅'),
          ),
        ],
      ),
    );
    if (code == null || code.isEmpty) return;
    await _store.toggleCode(code);
    unawaited(_run());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('自动化离线'),
        actions: [
          IconButton(
            tooltip: '订阅番号',
            icon: const Icon(Icons.add),
            onPressed: _addCode,
          ),
          IconButton(
            tooltip: '立即查新离线',
            icon: _running
                ? const SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            onPressed: _running ? null : _run,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _store,
        builder: (context, _) {
          final cats = <String>[
            '发现', '全部', '等待', '离线中', '已入库', '失败', '订阅',
          ];
          int countOf(String c) => switch (c) {
            '发现' => _discover.length,
            '订阅' => _store.subs.where((e) => e.enabled).length,
            '全部' => _store.tasks.length,
            _ => _store.tasks.where((t) => t.status.label == c).length,
          };
          final tasks = _category == '全部'
              ? _store.tasks
              : _store.tasks
                  .where((t) => t.status.label == _category).toList();
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 左边分类栏（MP 网站版式）。
              SizedBox(
                width: 104,
                child: ListView(
                  key: const ValueKey('mp-auto-left-categories'),
                  children: [
                    for (final c in cats)
                      ListTile(
                        key: ValueKey('mp-cat-$c'),
                        dense: true,
                        selected: _category == c,
                        title: Text(c),
                        trailing: Text('${countOf(c)}'),
                        onTap: () => setState(() => _category = c),
                      ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              // 右边视频/任务列表。
              Expanded(
                child: ListView(
                  key: const ValueKey('mp-auto-right-list'),
                  padding: const EdgeInsets.all(12),
                  children: [
                    const Text(
                      '订阅女优/番号自动离线（115/PikPak，额度 1500、'
                      '按番号去重），完成清广告、刮削分类入库通知群里。'
                      '发磁力给段德自动建任务。没登录网盘不跑。',
                    ),
                    if (_note.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(_note, key: const ValueKey('mp-auto-note')),
                    ],
                    const SizedBox(height: 12),
                    if (_category == '发现') ...[
                      const Text('磁力站 JavDB 最新视频，卡片点订阅自动离线入库'),
                      const SizedBox(height: 8),
                      if (_discoverLoading)
                        const Center(child: CircularProgressIndicator())
                      else if (_discoverError.isNotEmpty) ...[
                        Text(_discoverError,
                            key: const ValueKey('mp-discover-error')),
                        TextButton(
                          key: const ValueKey('mp-discover-retry'),
                          onPressed: _loadDiscover,
                          child: const Text('重试'),
                        ),
                      ] else if (_discover.isEmpty)
                        const Text('暂无可订阅视频')
                      else
                        for (final m in _discover)
                          Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                            key: ValueKey('mp-discover-${m.number}'),
                            leading: m.poster.isEmpty
                                ? const Icon(Icons.movie)
                                : Image.network(m.poster, width: 44,
                                    height: 60, fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const Icon(Icons.movie)),
                            title: Text(
                              m.title.isEmpty ? m.number : m.title,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              '${m.number}'
                              '${m.releaseDate.isEmpty ? '' : ' · ${m.releaseDate}'}'
                              '${m.hasCnsub ? ' · 中字' : ''}'
                              '${m.magnetsCount > 0 ? ' · 磁力${m.magnetsCount}条' : ''}'),
                            trailing: _store.isSubscribed(
                                    'code:${canonicalAvCodeKey(m.number)}')
                                ? const Text('已订阅')
                                : FilledButton(
                                    key: ValueKey('mp-subscribe-${m.number}'),
                                    onPressed: () async {
                                      await _store.toggleCode(m.number,
                                          title: m.title);
                                      unawaited(_run());
                                    },
                                    child: const Text('订阅'),
                                  ),
                            ),
                          ),
                    ] else if (_category == '订阅') ...[
                      if (_store.subs.isEmpty)
                        const Text('暂无订阅：女优页点「订阅自动化」，或右上角订阅番号'),
                      for (final sub in _store.subs)
                        SwitchListTile(
                          key: ValueKey('mp-sub-${sub.key}'),
                          title: Text(sub.name),
                          subtitle: Text(sub.kind == MpSubKind.actress
                              ? '女优订阅 · 新作品自动离线'
                              : '番号订阅 · ${sub.code}'),
                          value: sub.enabled,
                          onChanged: (_) async {
                            if (sub.kind == MpSubKind.actress) {
                              await _store.toggleActress(
                                  personId: sub.personId, name: sub.name);
                            } else {
                              await _store.toggleCode(sub.code,
                                  title: sub.name);
                            }
                          },
                        ),
                    ] else ...[
                      Text('累计提交 ${_store.submittedTotal}/1500'),
                      if (tasks.isEmpty) const Text('暂无任务'),
                      for (final t in tasks)
                        ListTile(
                          key: ValueKey('mp-task-${t.id}'),
                          leading: t.cover.isEmpty
                              ? Icon(switch (t.status) {
                                  MpTaskStatus.waiting => Icons.schedule,
                                  MpTaskStatus.offlining =>
                                    Icons.cloud_download,
                                  MpTaskStatus.ingested =>
                                    Icons.check_circle,
                                  MpTaskStatus.failed =>
                                    Icons.error_outline,
                                })
                              : Image.network(t.cover, width: 44,
                                  height: 60, fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      const Icon(Icons.movie)),
                          title: Text(t.title, maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${t.code} · ${t.status.label}'
                            '${t.message.isEmpty ? '' : ' · ${t.message}'}',
                          ),
                          trailing: t.status == MpTaskStatus.failed
                              ? TextButton(
                                  onPressed: () async {
                                    await _store.retryTask(t.id);
                                    unawaited(_run());
                                  },
                                  child: const Text('重试'),
                                )
                              : null,
                        ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
