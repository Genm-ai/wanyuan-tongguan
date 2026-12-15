import 'dart:convert';

import 'drama_playback.dart';
import 'drama_site_content.dart';
import 'drama_sites.dart';
import 'plugin_manager.dart';

/// WASM 书源插件融合接入（12.93，用户令「按照上游的安装插件
/// 融合接进来」）：把已安装启用的 ZIP+WASM 插件按规格五大
/// 接口桥进小说侧统一内容链——discover 进分类列表、search 进
/// 站内搜索、detail+chapters 进标准详情页目录、content 的
/// blocks 拼正文走 `novel://` 进番茄小说阅读器（与原有书源
/// 同一阅读口径）。原有书源引擎/规则解析一行不动，本客户端
/// 只新增并存。
///
/// 书号/章号一律带 `wasm:<pluginId>:` 命名空间（12.92 治理
/// 口径），防与番茄书、原有书源、其他插件同号串书架/历史/
/// 离线缓存。插件未声明的能力诚实报错，不假装通；只声明
/// search/detail/chapters/content、没声明 discover 的插件是
/// 合法形态（规格明许），走 searchOnly 站内搜索，不拿 catalog
/// 撞 discover 把换站整页打死（2026-12-15 用户报障：核心站能
/// 听读、换一个小说站就报未声明 discover）。
class PluginContentClient extends DramaSiteContentClient
    implements SearchOnlyContentClient {
  PluginContentClient(
    this.plugin, {
    PluginManager? manager,
    Future<Map<String, dynamic>> Function(
      String op,
      Map<String, dynamic> request,
    )?
    invokeOverride,
  }) : _invoke =
           invokeOverride ??
           ((op, request) => (manager ?? PluginManager.instance).invokeOp(
             plugin,
             op,
             request,
           ));

  final InstalledPlugin plugin;

  @override
  bool get searchOnly =>
      !plugin.capabilities.contains('discover') &&
      plugin.capabilities.contains('search');
  final Future<Map<String, dynamic>> Function(
    String op,
    Map<String, dynamic> request,
  )
  _invoke;

  /// discover 分页游标缓存：分类 id → 页码 → 请求该页用的
  /// cursor（规格 cursor 分页，壳侧 catalog 是页码口径）。
  final Map<String, Map<int, String?>> _cursors = {};

  String _bookKey(String bookId) => 'wasm:${plugin.id}:$bookId';

  /// 剥命名空间取插件内 bookId；裸 id（旧收藏/直达）原样认。
  String _rawBookId(String seriesId) {
    final prefix = 'wasm:${plugin.id}:';
    return seriesId.startsWith(prefix)
        ? seriesId.substring(prefix.length)
        : seriesId;
  }

  DramaSiteItem _itemOf(Map<String, dynamic> raw) {
    final item = PluginDiscoverItem.fromJson(raw, pluginId: plugin.id);
    final pic = dramaCoverOf(raw);
    return DramaSiteItem(
      id: item.namespacedBookId,
      title: item.title,
      cover: pic.url.isNotEmpty ? pic.url : item.coverUrl,
      picHeaders: pic.headers,
      remark: [
        if (item.author.isNotEmpty) item.author,
        if (item.latestChapter.isNotEmpty) item.latestChapter,
      ].join(' · '),
      category: item.category,
    );
  }

  List<DramaSiteItem> _itemsOf(Map<String, dynamic> data) {
    final raw = (data['items'] as List?) ?? const [];
    return [
      for (final entry in raw.whereType<Map>())
        if ((entry['bookId'] ?? '').toString().isNotEmpty)
          _itemOf(entry.cast<String, dynamic>()),
    ];
  }

  @override
  Future<List<DramaSiteCategory>> categories() async {
    // 没 discover 的插件没有发现频道可探：分类条只给「搜索」，
    // 单源页据 searchOnly 画站内搜索框。
    if (!plugin.capabilities.contains('discover')) {
      return [const DramaSiteCategory('search', '搜索')];
    }
    // meta 探测发现频道；插件没实现 meta/没给频道时退单分类，
    // discover 不带 channel 约束照常取数。
    try {
      final meta = await _invoke('meta', const {});
      final channels = (meta['discoverChannels'] as List?) ?? const [];
      final categories = <DramaSiteCategory>[
        for (final entry in channels.whereType<Map>())
          if ((entry['id'] ?? '').toString().isNotEmpty)
            DramaSiteCategory(
              entry['id'].toString(),
              (entry['name'] ?? entry['id']).toString(),
            ),
      ];
      if (categories.isNotEmpty) return categories;
    } catch (_) {
      // meta 不是必填能力，探测失败不挡 discover 本身。
    }
    return [const DramaSiteCategory('all', '全部')];
  }

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async {
    // 没声明 discover 就没有目录可取：回空页不抛错。首页轮播、
    // 统一浏览、源检测等 catalog 调用方都按空处理，不再整页
    // 报「未声明 discover 能力」；进书走 search。
    if (!plugin.capabilities.contains('discover')) {
      return const DramaSiteCatalogPage(items: [], hasMore: false);
    }
    final channel = (categoryId.isEmpty || categoryId == 'all')
        ? 'featured'
        : categoryId;
    final pageCursors = _cursors.putIfAbsent(categoryId, () => {});
    if (page <= 1) pageCursors[1] = null;
    final cursor = pageCursors[page];
    if (page > 1 && cursor == null && !pageCursors.containsKey(page)) {
      // 没走过上一页拿不到游标：诚实回空，不拿首页冒充翻页。
      return const DramaSiteCatalogPage(items: [], hasMore: false);
    }
    final data = await _invoke('discover', {
      'channel': channel,
      'cursor': cursor,
      'limit': 30,
    });
    final next = data['nextCursor']?.toString();
    if (next != null && next.isNotEmpty) pageCursors[page + 1] = next;
    final items = _itemsOf(data);
    return DramaSiteCatalogPage(
      items: items,
      hasMore: data['hasMore'] == true && next != null && next.isNotEmpty,
    );
  }

  @override
  Future<List<DramaSiteItem>> search(String query) async {
    if (!plugin.capabilities.contains('search')) return const [];
    final data = await _invoke('search', {
      'query': query,
      'cursor': null,
      'limit': 30,
    });
    return _itemsOf(data);
  }

  @override
  Future<DramaSiteDetail> detail(String seriesId) async {
    final bookId = _rawBookId(seriesId);
    final detail = await _invoke('detail', {'bookId': bookId});
    final episodes = <DramaSiteEpisode>[];
    String? cursor;
    // 目录分页全量拉（上限 20 页防插件死循环回游标）。
    for (var round = 0; round < 20; round++) {
      final data = await _invoke('chapters', {
        'bookId': bookId,
        'cursor': cursor,
        'limit': 200,
      });
      final chapters = (data['chapters'] as List?) ?? const [];
      for (final entry in chapters.whereType<Map>()) {
        final chapterId = (entry['chapterId'] ?? '').toString();
        if (chapterId.isEmpty) continue;
        episodes.add(
          DramaSiteEpisode(
            videoId: jsonEncode({'bookId': bookId, 'chapterId': chapterId}),
            title: (entry['title'] ?? '正文').toString(),
            seriesId: _bookKey(bookId),
          ),
        );
      }
      final next = data['nextCursor']?.toString();
      if (data['hasMore'] != true || next == null || next.isEmpty) break;
      if (next == cursor) break;
      cursor = next;
    }
    if (episodes.isEmpty) {
      throw StateError('该插件书籍目录为空');
    }
    final tags = (detail['tags'] as List?) ?? const [];
    final pic = dramaCoverOf(detail);
    return DramaSiteDetail(
      id: _bookKey(bookId),
      title: (detail['title'] ?? '').toString(),
      cover: pic.url,
      picHeaders: pic.headers,
      synopsis: (detail['intro'] ?? '').toString(),
      extra: {
        if ((detail['author'] ?? '').toString().isNotEmpty)
          '作者': detail['author'].toString(),
        if ((detail['category'] ?? '').toString().isNotEmpty)
          '分类': detail['category'].toString(),
        if (tags.isNotEmpty) '标签': tags.join(' / '),
        if ((detail['latestChapter'] ?? '').toString().isNotEmpty)
          '最新章节': detail['latestChapter'].toString(),
      },
      episodes: episodes,
    );
  }

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async {
    String bookId = '';
    String chapterId = '';
    try {
      final decoded = jsonDecode(episode.videoId);
      if (decoded is Map) {
        bookId = (decoded['bookId'] ?? '').toString();
        chapterId = (decoded['chapterId'] ?? '').toString();
      }
    } catch (_) {}
    if (bookId.isEmpty || chapterId.isEmpty) {
      throw StateError('插件章节标识损坏，无法取正文');
    }
    final data = await _invoke('content', {
      'bookId': bookId,
      'chapterId': chapterId,
    });
    final blocks = (data['blocks'] as List?) ?? const [];
    final parts = <String>[];
    for (final entry in blocks.whereType<Map>()) {
      final type = (entry['type'] ?? '').toString();
      final text = (entry['text'] ?? '').toString().trim();
      switch (type) {
        case 'heading':
        case 'paragraph':
          if (text.isNotEmpty) parts.add(text);
        case 'image':
          final url = (entry['url'] ?? '').toString();
          if (url.isNotEmpty) parts.add(url);
        case 'divider':
          parts.add('———');
        default:
          if (text.isNotEmpty) parts.add(text);
      }
    }
    // 规格外兜底：个别插件直接回 text/content 纯文本字段。
    if (parts.isEmpty) {
      final text = (data['text'] ?? data['content'] ?? '').toString().trim();
      if (text.isNotEmpty) parts.add(text);
    }
    final content = parts.join('\n\n').trim();
    if (content.isEmpty) {
      throw StateError('该章节正文为空');
    }
    return DramaPlaySource(
      url:
          'novel://${jsonEncode({'title': (data['title'] ?? episode.title).toString(), 'content': content})}',
    );
  }
}
