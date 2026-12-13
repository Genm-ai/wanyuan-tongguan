import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/drama_site_content.dart';
import '../../services/drama_site_play.dart';
import '../../services/drama_sites.dart';
import '../../services/midnight_gate.dart';
import '../../services/section_refresh_gate.dart';
import '../../services/source_registry.dart';
import 'film_strip_preview.dart';
import 'hourly_rotation.dart';

/// 影视区胶片带取数（可注入单测）：给站 id + 当前分类 id，
/// 回排名作品条目（已过滤/截断的原始条目，顺序即排名）。
typedef FilmSiteStripLoader =
    Future<List<DramaSiteItem>> Function(String siteId, String categoryId);

/// 排名卡挑选（纯函数）：只留有封面的非 folder 视频卡，按 id
/// 去重保序（站返回顺序即热门/最新排名），截前 [limit] 张。
List<DramaSiteItem> pickFilmStripRankingItems(
  List<DramaSiteItem> items, {
  int limit = 8,
}) {
  final seen = <String>{};
  final picked = <DramaSiteItem>[];
  for (final item in items) {
    if (item.isFolder || item.cover.trim().isEmpty) continue;
    if (!seen.add(item.id)) continue;
    picked.add(item);
    if (picked.length >= limit) break;
  }
  return picked;
}

/// 热门/排名分类挑选（纯函数）：分类名含热门/排行/排名/hot 的
/// 优先（胶卷带是排名轮播，不跟当前网格分类走）；没有就回
/// [fallback]（当前分类，最新口径）。
String pickFilmStripCategoryId(
  List<DramaSiteCategory> categories,
  String fallback,
) {
  for (final category in categories) {
    final name = category.name;
    if (name.contains('热门') ||
        name.contains('排行') ||
        name.contains('排名') ||
        name.toLowerCase().contains('hot')) {
      return category.id;
    }
  }
  return fallback;
}

/// 默认取数：当前站热门分类（无热门用当前分类）第一页；
/// 取不到/为空再兜底 `all` 首页。成人站门禁未过不取数
/// （与网格同一口径，门禁已过才显示）。
Future<List<DramaSiteItem>> loadFilmSiteStripItems(
  String siteId,
  String categoryId,
) async {
  await MidnightGate.ensureLoaded();
  final siteName =
      SourceRegistry.instance.customById(siteId)?.name ??
      dramaSiteById(siteId).name;
  if (!MidnightGate.activated.value && MidnightGate.isAdultName(siteName)) {
    return const [];
  }
  final client = await SourceRegistry.instance.clientFor(siteId);
  if (client == null) return const [];
  var target = categoryId;
  try {
    final categories = await client.categories().timeout(
      const Duration(seconds: 6),
    );
    target = pickFilmStripCategoryId(categories, categoryId);
  } catch (_) {
    // 分类取不到就用当前分类，不挡胶卷带。
  }
  try {
    final page = await client
        .catalog(target, 1)
        .timeout(const Duration(seconds: 20));
    final picked = pickFilmStripRankingItems(page.items, limit: 24);
    if (picked.isNotEmpty) return picked;
  } catch (_) {
    // 落兜底。
  }
  if (target == 'all') return const [];
  final page = await client
      .catalog('all', 1)
      .timeout(const Duration(seconds: 20));
  return pickFilmStripRankingItems(page.items, limit: 24);
}

/// 影视区分类胶囊行正上方的排名胶卷带（2026-12-09 用户令）：
/// 当前站热门/排名作品卡（封面+标题+TOP 排名角标），从右到左
/// 滚动、可见卡静音预览播放，点卡进详情。
///
/// 海报先行：取数中先占位画骨架带（不整条消失，用户能看见
/// 这里有胶卷带）；取流失败保持海报（[FilmStripPreview] 口径）；
/// 取数失败保留占位带可点重试，不静默隐藏。
///
/// 定根（12.70 不显示）：旧实现从首页书城流 state.items 里筛
/// `engine:` 卡，而影视 tab 内容是 DramaSiteGrid 站目录、根本
/// 不进 state.items，恒为空被整条隐藏。本组件改为自取当前站
/// catalog，与网格同一取数链。
class FilmSiteStrip extends StatefulWidget {
  const FilmSiteStrip({
    super.key,
    required this.siteId,
    required this.categoryId,
    this.loader,
  });

  final String siteId;
  final String categoryId;

  /// 测试注入取数；为空走 [loadFilmSiteStripItems]。
  final FilmSiteStripLoader? loader;

  @override
  State<FilmSiteStrip> createState() => _FilmSiteStripState();
}

class _FilmSiteStripState extends State<FilmSiteStrip> {
  /// 排名池（顺序即排名，角标 TOP 用池内原名次）。
  List<DramaSiteItem> _pool = const [];

  /// 本小时显示的一批（每小时轮换，同小时稳定、跨小时换批）。
  List<(DramaSiteItem, int)> _items = const [];
  bool _loading = true;
  bool _failed = false;
  int _generation = 0;
  int? _bucket;
  Timer? _hourTimer;

  @override
  void initState() {
    super.initState();
    _load();
    // 跨小时自动换一批（不重取数，只对排名池重新取样）。
    _hourTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted || _pool.isEmpty) return;
      if (_bucket != hourlyBucket(DateTime.now())) {
        setState(_resample);
      }
    });
  }

  @override
  void dispose() {
    _hourTimer?.cancel();
    super.dispose();
  }

  void _resample() {
    _bucket = hourlyBucket(DateTime.now());
    final ranked = [for (var i = 0; i < _pool.length; i++) (_pool[i], i + 1)];
    _items = hourlySample(ranked, 8, salt: 'film-strip:${widget.siteId}');
  }

  @override
  void didUpdateWidget(FilmSiteStrip old) {
    super.didUpdateWidget(old);
    if (old.siteId != widget.siteId) _load();
  }

  Future<void> _load({bool manual = false}) async {
    final generation = ++_generation;
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      // 胶片带按站 24 小时缓存（2026-12-14 用户令）：24 小时内
      // 切回该站出落盘排名池不重拉（小时轮换只对池子换批，
      // 不取数）；满 24 小时才真拉重新计时。注入 loader 的测试
      // 不走缓存。点占位重试是手动动作，走 _load(manual: true)。
      final stripKey = SectionRefreshGate.gridKey(
        scope: 'film-strip',
        siteId: widget.siteId,
        categoryId: 'all',
      );
      List<DramaSiteItem>? items;
      if (widget.loader == null && !manual) {
        items = (await SectionRefreshGate.instance.freshGrid(
          stripKey,
        ))?.items;
        if (!mounted || generation != _generation) return;
      }
      if (items == null) {
        final loader = widget.loader ?? loadFilmSiteStripItems;
        items = await loader(widget.siteId, widget.categoryId);
        if (widget.loader == null && items.isNotEmpty) {
          unawaited(
            SectionRefreshGate.instance.saveGrid(
              stripKey,
              items,
              hasMore: false,
            ),
          );
        }
      }
      if (!mounted || generation != _generation) return;
      final loadedItems = items;
      setState(() {
        _pool = pickFilmStripRankingItems(loadedItems, limit: 24);
        _resample();
        _loading = false;
        _failed = _items.isEmpty;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _pool = const [];
        _items = const [];
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      // 海报先行占位：与真带同高（卡 176 + 圆点行），版式不跳。
      return GestureDetector(
        key: const ValueKey('film-site-strip-placeholder'),
        onTap: _failed ? () => _load(manual: true) : null,
        child: SizedBox(
          height: kFilmStripPreviewHeight,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (var i = 0; i < 6; i++)
                Container(
                  width: 104,
                  margin: const EdgeInsets.only(right: 10, top: 8, bottom: 28),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: i == 0
                      ? Text(
                          _loading ? '胶卷加载中…' : '胶卷暂无 · 点我重试',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.55),
                            fontSize: 12,
                          ),
                        )
                      : null,
                ),
            ],
          ),
        ),
      );
    }
    final byId = {for (final (item, _) in _items) item.id: item};
    return FilmStripPreview(
      items: [
        for (final (item, rank) in _items)
          FilmStripItem(
            id: item.id,
            title: item.title,
            cover: item.cover,
            badge:
                'TOP$rank'
                '${item.category.isEmpty ? '' : ' · ${item.category}'}',
            coverHeaders: item.picHeaders,
          ),
      ],
      resolve: (stripItem) async {
        final item = byId[stripItem.id];
        if (item == null) return null;
        final source = await resolveSitePreviewSource(widget.siteId, item);
        return source == null
            ? null
            : FilmStripSource(source.url, keyHex: source.keyHex);
      },
      onTap: (stripItem) {
        final item = byId[stripItem.id];
        if (item != null) {
          unawaited(openDramaSiteItem(context, widget.siteId, item));
        }
      },
    );
  }
}
