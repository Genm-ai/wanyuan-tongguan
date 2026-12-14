/// 自动化离线控制台（网盘页签子页，2026-12-14 用户令
/// 「做到那个页签里」）：订阅/任务/重试都在这里；网盘
/// 多媒体播放首页保留不动，本页只是新增入口。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../actress/actress_javdb_image.dart';
import '../actress/actress_models.dart' show canonicalAvCodeKey;
import '../actress/javdb_api.dart';
import 'mp_auto_offline.dart';

/// 发现列表取数（生产 JavDB 最新作品按页取，测试注入假件）。
typedef MpDiscoverLoader = Future<List<JavdbMovie>> Function(int page);

class MpAutoOfflinePage extends StatefulWidget {
  const MpAutoOfflinePage({super.key, this.discoverLoader, this.runner});
  final MpDiscoverLoader? discoverLoader;

  /// 查新离线运行（生产自动化离线服务，测试注入假件免真网）。
  final Future<MpRunResult> Function()? runner;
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
  int _discoverPage = 0;
  bool _discoverHasMore = true;
  bool _discoverLoadingMore = false;
  final _rightScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_store.ensureLoaded());
    unawaited(_loadDiscover());
    // 滑到底自动翻页加载更多（按钮兜底）。
    _rightScroll.addListener(() {
      if (_category != '发现' || !_rightScroll.hasClients) return;
      final pos = _rightScroll.position;
      if (pos.pixels >= pos.maxScrollExtent - 400) {
        unawaited(_loadDiscover(more: true));
      }
    });
  }

  @override
  void dispose() {
    _rightScroll.dispose();
    super.dispose();
  }

  Future<void> _loadDiscover({bool more = false}) async {
    if (more) {
      if (_discoverLoading || _discoverLoadingMore || !_discoverHasMore) {
        return;
      }
      setState(() => _discoverLoadingMore = true);
    } else {
      setState(() { _discoverLoading = true; _discoverError = ''; });
    }
    final page = more ? _discoverPage + 1 : 1;
    try {
      final loader = widget.discoverLoader ??
          (int p) => JavdbApiClient().latestMovies(page: p);
      final movies = await loader(page);
      if (!mounted) return;
      final fresh = [for (final m in movies) if (m.number.isNotEmpty) m];
      setState(() {
        if (more) {
          final seen = {for (final m in _discover) m.number};
          _discover = [
            ..._discover,
            for (final m in fresh)
              if (!seen.contains(m.number)) m,
          ];
        } else {
          _discover = fresh;
        }
        _discoverPage = page;
        // 空页即到底；有货就还能继续翻。
        _discoverHasMore = fresh.isNotEmpty;
        _discoverLoading = false;
        _discoverLoadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _discoverLoading = false;
        _discoverLoadingMore = false;
        if (!more) _discoverError = '网站视频列表加载失败，点重试';
      });
      if (more) {
        setState(() => _note = '翻页加载失败，再点加载更多重试');
      }
    }
  }

  Future<void> _run() async {
    setState(() => _running = true);
    final r = await (widget.runner ?? MpAutoOfflineService.instance.runOnce)();
    if (!mounted) return;
    setState(() {
      _running = false;
      _note = r.message;
    });
  }

  Future<void> _subscribeMovie(JavdbMovie m) async {
    await _store.subscribeCode(m.number,
        title: m.title, movieId: m.id, cover: m.poster);
    unawaited(_run());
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
    await _store.subscribeCode(code);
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
                width: 76,
                child: ListView(
                  key: const ValueKey('mp-auto-left-categories'),
                  children: [
                    for (final c in cats)
                      ListTile(
                        key: ValueKey('mp-cat-$c'),
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                        selected: _category == c,
                        title: Text(c, style: const TextStyle(fontSize: 13)),
                        trailing: Text('${countOf(c)}',
                            style: const TextStyle(fontSize: 12)),
                        onTap: () => setState(() => _category = c),
                      ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              // 右边视频/任务列表。
              Expanded(
                child: ListView(
                  controller: _rightScroll,
                  key: const ValueKey('mp-auto-right-list'),
                  padding: const EdgeInsets.all(12),
                  children: [
                    const Text(
                      '订阅女优/番号自动离线（115/PikPak，额度 1500、'
                      '按番号去重），完成清广告、刮削分类入库私发通知你。'
                      '发磁力给段德自动建任务。没登录网盘先备磁力。',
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
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            childAspectRatio: 0.62,
                          ),
                          itemCount: _discover.length,
                          itemBuilder: (context, i) {
                            final m = _discover[i];
                            final subscribed = _store.isSubscribed(
                                'code:${canonicalAvCodeKey(m.number)}');
                            return Card(
                              margin: EdgeInsets.zero,
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                key: ValueKey('mp-discover-${m.number}'),
                                onTap: subscribed
                                    ? null
                                    : () => _subscribeMovie(m),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: m.poster.isEmpty &&
                                              m.previewImages.isEmpty
                                          ? const Icon(Icons.movie, size: 40)
                                          : ActressNetImage(
                                              url: m.poster,
                                              // cover 取不到落 thumb/
                                              // 剧照，不许没封面。
                                              fallbackUrl:
                                                  m.thumbUrl.isNotEmpty &&
                                                          m.thumbUrl !=
                                                              m.poster
                                                      ? m.thumbUrl
                                                      : (m.previewImages
                                                              .isEmpty
                                                          ? ''
                                                          : m.previewImages
                                                              .first),
                                            ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            m.title.isEmpty
                                                ? m.number
                                                : m.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 13),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '${m.number}'
                                            '${m.releaseDate.isEmpty ? '' : ' · ${m.releaseDate}'}'
                                            '${m.hasCnsub ? ' · 中字' : ''}'
                                            '${m.magnetsCount > 0 ? ' · 磁力${m.magnetsCount}条' : ' · 暂无磁力，订阅等磁力'}',
                                            style: const TextStyle(
                                                fontSize: 11),
                                          ),
                                          const SizedBox(height: 6),
                                          SizedBox(
                                            width: double.infinity,
                                            child: subscribed
                                                ? const Text('已订阅',
                                                    textAlign:
                                                        TextAlign.center)
                                                : FilledButton(
                                                    key: ValueKey(
                                                        'mp-subscribe-${m.number}'),
                                                    onPressed: () =>
                                                        _subscribeMovie(m),
                                                    child: const Text('订阅'),
                                                  ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      if (_discover.isNotEmpty && _discoverHasMore)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: _discoverLoadingMore
                              ? const Center(
                                  child: CircularProgressIndicator())
                              : OutlinedButton(
                                  key: const ValueKey('mp-discover-more'),
                                  onPressed: () =>
                                      _loadDiscover(more: true),
                                  child: const Text('加载更多'),
                                ),
                        )
                      else if (_discover.isNotEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Center(child: Text('到底了')),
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
                              : SizedBox(
                                  width: 44, height: 60,
                                  child: ActressNetImage(url: t.cover)),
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
