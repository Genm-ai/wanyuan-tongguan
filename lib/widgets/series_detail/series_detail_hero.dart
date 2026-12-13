import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../copyable_text.dart';
import '../home/home_design.dart';
import 'series_detail_theme.dart';

/// 头部：封面、标题、`全80集 · 8.7万次播放`、分类标签，紧接播放 / 收藏。
///
/// 尺寸：外边距 4/16，封面 96×136 圆角 6；标题手机 8sp
/// （12.89 用户令改 8；原 26sp 太大，截图实报），宽屏按比例
/// 12sp，行高 1.35，长标题完整换行不截断；状态行 12
/// （1.5 行高），标签 11（1.5 行高，胶囊高 20.5）；动作行
/// 上距 14、间距 8、高 40。
class SeriesDetailHero extends StatelessWidget {
  const SeriesDetailHero({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.statusLine,
    required this.categories,
    required this.playLabel,
    required this.playEnabled,
    required this.onPlay,
    required this.saved,
    required this.shelfEnabled,
    required this.shelfBusy,
    required this.onToggleShelf,
  });

  final String title;

  /// 已解析成绝对地址；空串表示没有封面。
  final String coverUrl;
  final String statusLine;
  final List<String> categories;
  final String playLabel;
  final bool playEnabled;
  final VoidCallback onPlay;
  final bool saved;
  final bool shelfEnabled;
  final bool shelfBusy;
  final VoidCallback onToggleShelf;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _cover(palette),
              const SizedBox(width: 14),
              Expanded(child: _titleColumn(context, palette)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: _actions(palette),
        ),
      ],
    );
  }

  Widget _titleColumn(BuildContext context, HomePalette palette) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        // #477：剧名可长按复制（交互取舍见 CopyableText）。
        // 长标题完整换行不截断（12.89 与 DetailHero 同口径）。
        child: CopyableText(
          title,
          textKey: const ValueKey('series-detail-title'),
          style: TextStyle(
            fontSize: 10, // 全部详情页标题统一 10（2026-12-13）
            height: 1.35,
            fontWeight: FontWeight.w700,
            color: palette.ink,
          ),
        ),
      ),
      if (statusLine.isNotEmpty)
        Text(
          statusLine,
          key: const ValueKey('series-detail-status'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, height: 1.5, color: palette.muted),
        ),
      if (categories.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(
          key: const ValueKey('series-detail-categories'),
          spacing: 6,
          runSpacing: 6,
          children: [for (final name in categories) _tag(palette, name)],
        ),
      ],
    ],
  );

  Widget _tag(HomePalette palette, String name) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
    decoration: BoxDecoration(
      color: palette.soft,
      borderRadius: BorderRadius.circular(99),
      border: palette.eink ? Border.all(color: palette.line) : null,
    ),
    child: Text(
      name,
      style: TextStyle(fontSize: 11, height: 1.5, color: palette.muted),
    ),
  );

  Widget _cover(HomePalette palette) => Container(
    width: 96,
    height: 136,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      border: palette.eink ? Border.all(color: palette.line) : null,
    ),
    child: coverUrl.isEmpty
        ? ColoredBox(
            color: palette.soft,
            child: Icon(LucideIcons.clapperboard, color: palette.muted),
          )
        : Stack(
            fit: StackFit.expand,
            children: [
              // 补边层：同图 cover 铺满整框再模糊，封面比例与框不合
              // 时完整显示不露空边。
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: CachedNetworkImage(
                  imageUrl: coverUrl,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => ColoredBox(color: palette.soft),
                ),
              ),
              // 主图层：整图按原比例放进框里，不裁左右、不拉变形。
              CachedNetworkImage(
                imageUrl: coverUrl,
                fit: BoxFit.contain,
                errorWidget: (_, _, _) => ColoredBox(
                  color: palette.soft,
                  child: Icon(LucideIcons.clapperboard, color: palette.muted),
                ),
              ),
            ],
          ),
  );

  Widget _actions(HomePalette palette) => Row(
    key: const ValueKey('series-detail-actions'),
    children: [
      Expanded(
        child: FilledButton(
          key: const ValueKey('series-detail-play-button'),
          onPressed: playEnabled ? onPlay : null,
          style: FilledButton.styleFrom(
            backgroundColor: seriesAccent(palette),
            foregroundColor: seriesOnAccent(palette),
            disabledBackgroundColor: palette.soft,
            disabledForegroundColor: palette.muted,
            elevation: 0,
            minimumSize: const Size(0, 40),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.play, size: 18),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  playLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: 8),
      OutlinedButton(
        key: const ValueKey('series-detail-fav-button'),
        onPressed: shelfBusy || !shelfEnabled ? null : onToggleShelf,
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.ink,
          backgroundColor: palette.surface,
          disabledForegroundColor: palette.muted,
          side: BorderSide(color: palette.line),
          minimumSize: const Size(0, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 13),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 版式稿的收藏是描边星形（收藏态由文字「已收藏」表达）。
            const Icon(LucideIcons.star, size: 16),
            const SizedBox(width: 4),
            Text(saved ? '已收藏' : '收藏'),
          ],
        ),
      ),
    ],
  );
}
