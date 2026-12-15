import 'dart:async';

import '../models/media_item.dart';
import 'library_store.dart';
import 'media_history_store.dart';
import 'shelf_store.dart';

/// 历史自动入书架（2026-12-09 用户令）：看过的视频/小说/漫画/短剧/听书
/// 自动进书架，按区分类展示；书架页打开/历史变化时把历史快照同步进
/// [ShelfStore]（自动条目带 auto 标记，手动收藏不受影响）。
///
/// 去重口径与书架一致（kind + seriesId/id）；addedAt 用历史时间，重复观看
/// 只更新时间与卡面字段。用户删掉的自动条目记墓碑（见 ShelfStore），
/// 同步不会把它复活；再次观看（历史时间变新）则重新入架。
class HistoryShelfSync {
  HistoryShelfSync._();

  static bool _running = false;
  static String _lastSignature = '';

  /// 历史条目 → 书架卡。无标题/无 id 的脏条目返回 null。
  static MediaItem? itemFromHistory(Map<String, dynamic> entry) {
    final id = historyContentId(entry);
    final title = entry['title']?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final kind = entry['kind']?.toString() ?? 'book';
    return MediaItem(
      // 条目 id 必须用 contentId（真实 bookId）：entry['id'] 是历史
      // 作用域键 `audio:engine:…`/`manga:engine:…`，拿它当 id 入架，
      // 书架点开认不出站内条目，掉进番茄详情页报「该书不存在」
      // （2026-12-16 飞卢听书实报）。老历史没 contentId 时剥前缀兜底。
      id: unscopedEngineId(id),
      title: title,
      cover: entry['cover']?.toString() ?? '',
      author: entry['author']?.toString() ?? '',
      badge: entry['badge']?.toString() ?? '',
      ep: entry['ep']?.toString() ?? '',
      kind: kind,
      seriesId: entry['seriesId'] == null
          ? null
          : unscopedEngineId(entry['seriesId'].toString()),
      episodeId: entry['episodeId']?.toString(),
      source: entry['source']?.toString() ?? 'fanqie',
      // 历史里保存的播放线路随自动入架进书架，书架打开按
      // 原来源原线路续播。
      playRouteOrigin: entry['playRouteOrigin']?.toString() ?? '',
      playRouteId: entry['playRouteId']?.toString() ?? '',
      playRouteLabel: entry['playRouteLabel']?.toString() ?? '',
    );
  }

  static int timeOf(Map<String, dynamic> entry) =>
      (entry['time'] as num?)?.toInt() ?? 0;

  /// 同步一轮；签名没变直接跳过（书架页每次 _load 都调，不重复写盘）。
  static Future<int> sync() async {
    if (_running) return 0;
    final history = LibraryStore.instance.historySnapshot();
    // v4：作用域 id 入架修正后强制重同步一轮，老自动条目
    // 按新口径归位（异 kind 旧记录在 upsert 里清掉）。
    final signature =
        'v4:${history.length}:${history.isEmpty ? 0 : timeOf(history.first)}';
    if (signature == _lastSignature) return 0;
    _running = true;
    try {
      final items = <(MediaItem, int)>[];
      for (final entry in history) {
        final item = itemFromHistory(entry);
        if (item != null) items.add((item, timeOf(entry)));
      }
      final changed = await ShelfStore.instance.upsertAutoHistory(items);
      _lastSignature = signature;
      return changed;
    } catch (_) {
      return 0;
    } finally {
      _running = false;
    }
  }

  static void resetForTest() {
    _lastSignature = '';
    _running = false;
  }
}
