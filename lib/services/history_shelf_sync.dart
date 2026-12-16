import 'dart:async';

import '../models/media_item.dart';
import 'library_store.dart';
import 'media_history_store.dart';
import 'play_route_save.dart' show playRouteHeadersOf;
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
    var kind = entry['kind']?.toString() ?? 'book';
    // 演员库历史身份翻译（2026-12-16 用户实报）：历史键是
    // `actress:work:<vodId/番号>`，原样入架打开会被解析成
    // 番号 `WORK:<…>`，本地库对不上、保存线路读不到，只能
    // 重新搜在线站被盾拦。来源字段在场认来源（本地库作品
    // local:<vodId>、按番号作品 code:<番号>）；老历史没来
    // 源时归一 local:<原 id> 回本地库拿数据库播放链接，
    // 库里没有详情页回落按番号搜。
    var itemId = unscopedEngineId(id);
    var seriesId = entry['seriesId'] == null
        ? null
        : unscopedEngineId(entry['seriesId'].toString());
    var source = entry['source']?.toString() ?? 'fanqie';
    var badge = entry['badge']?.toString() ?? '';
    final actressSource =
        source.startsWith('actress:local:') ||
            source.startsWith('actress:code:')
        ? source.substring('actress:'.length)
        : null;
    if (actressSource != null || itemId.startsWith('actress:work:')) {
      final ref = actressSource ?? ShelfStore.normalizeActressShelfId(itemId);
      itemId = ref;
      seriesId = ref;
      source = 'actress:$ref';
      kind = 'film';
      if (badge.isEmpty) badge = '演员库';
    }
    return MediaItem(
      // 条目 id 必须用 contentId（真实 bookId）：entry['id'] 是历史
      // 作用域键 `audio:engine:…`/`manga:engine:…`，拿它当 id 入架，
      // 书架点开认不出站内条目，掉进番茄详情页报「该书不存在」
      // （2026-12-16 飞卢听书实报）。老历史没 contentId 时剥前缀兜底。
      id: itemId,
      title: title,
      cover: entry['cover']?.toString() ?? '',
      author: entry['author']?.toString() ?? '',
      badge: badge,
      ep: entry['ep']?.toString() ?? '',
      kind: kind,
      seriesId: seriesId,
      episodeId: entry['episodeId']?.toString(),
      source: source,
      // 历史里保存的播放线路随自动入架进书架，书架打开按
      // 原来源原线路续播。
      playRouteOrigin: entry['playRouteOrigin']?.toString() ?? '',
      playRouteId: entry['playRouteId']?.toString() ?? '',
      playRouteLabel: entry['playRouteLabel']?.toString() ?? '',
      // 实际播放链接随自动入架进书架：打开直接播保存链接，
      // 不重新搜索（演员库=数据库链接，站点=站点链接）。
      playRouteUrl: entry['playRouteUrl']?.toString() ?? '',
      playRouteHeaders: playRouteHeadersOf(entry['playRouteHeaders']),
    );
  }

  static int timeOf(Map<String, dynamic> entry) =>
      (entry['time'] as num?)?.toInt() ?? 0;

  /// 同步一轮；签名没变直接跳过（书架页每次 _load 都调，不重复写盘）。
  static Future<int> sync() async {
    if (_running) return 0;
    final history = LibraryStore.instance.historySnapshot();
    // v5：演员库身份归一 + 实际播放链接入架后强制重同步
    // 一轮，老自动条目按新口径归位（异 kind 旧记录在
    // upsert 里清掉）。
    final signature =
        'v5:${history.length}:${history.isEmpty ? 0 : timeOf(history.first)}';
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
