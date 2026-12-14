import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../services/bottom_nav_prefs.dart';
import 'editable_bottom_nav_bar.dart';

/// 鸿蒙影视实验版分组底栏（2026-12-14 用户定版）：
/// 首页 | 多媒体 | 短剧（中间） | 阅读 | 我的。
/// 多媒体组 = 短剧/点播/演员库/网盘（直播随组），阅读组 =
/// 小说/漫画/听书（书架随组）；点分组展开子页签面板选哪个切
/// 哪个。中间短剧是全屏视频流界面（顶部搜索+推荐/看剧/漫剧/
/// 成人/最近/收藏分类，底部观看全集+选集+标题标签，即
/// DramaPage 现有版式），凸起圆钮直达。正式版不用此栏，零变化。
class GroupedBottomNavBar extends StatelessWidget {
  const GroupedBottomNavBar({
    super.key,
    required this.selectedId,
    required this.selectedColor,
    required this.unselectedColor,
    required this.indicatorColor,
    required this.onSelect,
  });

  final String selectedId;
  final Color selectedColor;
  final Color unselectedColor;
  final Color indicatorColor;
  final ValueChanged<String> onSelect;

  Future<void> _openGroup(BuildContext context, BottomNavGroup group) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.label,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                GridView.count(
                  crossAxisCount: 4,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.15,
                  children: [
                    for (final id in group.tabIds)
                      _GroupCell(
                        def: bottomNavTabDef(id),
                        label:
                            group.labelOverrides[id] ??
                            bottomNavTabDef(id).label,
                        selected: id == selectedId,
                        onTap: () => Navigator.pop(sheetContext, id),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked != null && picked != selectedId) onSelect(picked);
  }

  @override
  Widget build(BuildContext context) {
    final media = kBottomNavGroups[0];
    final reading = kBottomNavGroups[1];
    return SizedBox(
      height: 64,
      child: Row(
        children: [
          Expanded(child: _slot(context, 'home')),
          Expanded(child: _groupSlot(context, media)),
          Expanded(child: _centerSlot(context)),
          Expanded(child: _groupSlot(context, reading)),
          Expanded(child: _slot(context, 'mine')),
        ],
      ),
    );
  }

  Widget _slot(BuildContext context, String id) {
    final def = bottomNavTabDef(id);
    final selected = id == selectedId;
    final color = selected ? selectedColor : unselectedColor;
    return InkWell(
      key: Key('grouped_nav_$id'),
      onTap: () => onSelect(id),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            decoration: BoxDecoration(
              color: selected ? indicatorColor : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(def.icon, size: 22, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            def.label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupSlot(BuildContext context, BottomNavGroup group) {
    final selected = group.contains(selectedId);
    final color = selected ? selectedColor : unselectedColor;
    return InkWell(
      key: Key('grouped_nav_group_${group.id}'),
      onTap: () => _openGroup(context, group),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            decoration: BoxDecoration(
              color: selected ? indicatorColor : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              group.id == 'media'
                  ? LucideIcons.monitor_play
                  : LucideIcons.book_open,
              size: 22,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                group.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
              Icon(LucideIcons.chevron_up, size: 11, color: color),
            ],
          ),
        ],
      ),
    );
  }

  /// 中间短剧全屏视频流：凸起圆钮 + 标签，直达 DramaPage。
  Widget _centerSlot(BuildContext context) {
    final selected = selectedId == 'drama';
    return InkWell(
      key: const Key('grouped_nav_drama_center'),
      onTap: () => onSelect('drama'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Transform.translate(
            offset: const Offset(0, -6),
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selectedColor,
                boxShadow: [
                  BoxShadow(
                    color: selectedColor.withValues(alpha: 0.45),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: const Icon(
                LucideIcons.clapperboard,
                size: 23,
                color: Colors.white,
              ),
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -3),
            child: Text(
              '短剧',
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? selectedColor : unselectedColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupCell extends StatelessWidget {
  const _GroupCell({
    required this.def,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final BottomNavTabDef def;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: selected
          ? accent.withValues(alpha: 0.16)
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: Key('grouped_nav_cell_${def.id}'),
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? accent : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(def.icon, size: 24, color: selected ? accent : null),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? accent : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
