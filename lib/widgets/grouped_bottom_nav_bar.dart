import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../services/bottom_nav_prefs.dart';
import 'editable_bottom_nav_bar.dart';

/// 鸿蒙影视实验版分组底栏（2026-12-14 用户定版）：
/// 主底栏 首页 | 多媒体 | 短剧（中间） | 阅读 | 我的。
/// 进入哪个分组，底部导航栏跟着变成那个组的页签（用户
/// 2026-12-14 15:55 定版「进入那个页签底部导航栏要跟着变」）：
/// 进多媒体底栏显 短剧/点播/演员库/网盘（直播随组尾），
/// 进阅读显 小说/漫画/听书（书架随组尾）；组内点页签切页
/// 底栏保持组内形态，点「返回选择页签」回主底栏（页面不动）。
/// 页内返回选择页签面板选了组内页签，底栏同样跟随进组；
/// 选首页/我的回主底栏。中间短剧是全屏视频流直达，停主底栏。
/// 导航栏显示位置不变（用户补令）：恒在底部同一槽位同高度，
/// 只是栏内页签内容跟着变。
/// 正式版不用此栏，零变化。
class GroupedBottomNavBar extends StatefulWidget {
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

  @override
  State<GroupedBottomNavBar> createState() => _GroupedBottomNavBarState();
}

class _GroupedBottomNavBarState extends State<GroupedBottomNavBar> {
  /// 当前底栏形态：null = 主底栏，否则为分组 id（media/reading）。
  String? _groupId;

  /// 中间短剧直达时不跟随进多媒体组（短剧同属多媒体组，
  /// 但中间入口停在主底栏）。
  bool _suppressFollow = false;

  BottomNavGroup? get _group {
    for (final group in kBottomNavGroups) {
      if (group.id == _groupId) return group;
    }
    return null;
  }

  @override
  void didUpdateWidget(GroupedBottomNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedId == widget.selectedId) return;
    if (_suppressFollow) {
      _suppressFollow = false;
      return;
    }
    // 外部切页（页内返回选择页签面板等）：底栏跟随进组，
    // 首页/我的不在组内即回主底栏。
    _groupId = bottomNavGroupFor(widget.selectedId)?.id;
  }

  void _enterGroup(BottomNavGroup group) {
    setState(() => _groupId = group.id);
    // 已在组内页签就停在当前页，只换底栏；不在组内进组首个页签。
    if (!group.contains(widget.selectedId)) {
      widget.onSelect(group.tabIds.first);
    }
  }

  void _backToMain() => setState(() => _groupId = null);

  void _selectMain(String id) {
    setState(() => _groupId = null);
    widget.onSelect(id);
  }

  void _selectCenterDrama() {
    setState(() => _groupId = null);
    if (widget.selectedId != 'drama') _suppressFollow = true;
    widget.onSelect('drama');
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    return SizedBox(
      height: 64,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: group == null
            ? Row(
                key: const ValueKey('grouped_nav_main'),
                children: [
                  Expanded(child: _slot('home')),
                  Expanded(child: _groupSlot(kBottomNavGroups[0])),
                  Expanded(child: _centerSlot()),
                  Expanded(child: _groupSlot(kBottomNavGroups[1])),
                  Expanded(child: _slot('mine')),
                ],
              )
            : Row(
                key: ValueKey('grouped_nav_group_bar_${group.id}'),
                children: [
                  Expanded(child: _returnSlot()),
                  for (final id in group.tabIds)
                    Expanded(
                      child: _slot(
                        id,
                        label:
                            group.labelOverrides[id] ??
                            bottomNavTabDef(id).label,
                        inGroup: true,
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _slot(String id, {String? label, bool inGroup = false}) {
    final def = bottomNavTabDef(id);
    final selected = id == widget.selectedId;
    final color = selected ? widget.selectedColor : widget.unselectedColor;
    return InkWell(
      key: Key('grouped_nav_$id'),
      onTap: () => inGroup ? widget.onSelect(id) : _selectMain(id),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            decoration: BoxDecoration(
              color: selected ? widget.indicatorColor : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(def.icon, size: 22, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            label ?? def.label,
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

  /// 组内底栏首槽：返回选择页签，回主底栏（当前页面不动）。
  Widget _returnSlot() {
    return InkWell(
      key: const Key('grouped_nav_return'),
      onTap: _backToMain,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            child: Icon(
              LucideIcons.layout_grid,
              size: 22,
              color: widget.unselectedColor,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '返回选择页签',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: widget.unselectedColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupSlot(BottomNavGroup group) {
    final selected = group.contains(widget.selectedId);
    final color = selected ? widget.selectedColor : widget.unselectedColor;
    return InkWell(
      key: Key('grouped_nav_group_${group.id}'),
      onTap: () => _enterGroup(group),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
            decoration: BoxDecoration(
              color: selected ? widget.indicatorColor : Colors.transparent,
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
  Widget _centerSlot() {
    final selected = widget.selectedId == 'drama';
    return InkWell(
      key: const Key('grouped_nav_drama_center'),
      onTap: _selectCenterDrama,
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
                color: widget.selectedColor,
                boxShadow: [
                  BoxShadow(
                    color: widget.selectedColor.withValues(alpha: 0.45),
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
                color: selected
                    ? widget.selectedColor
                    : widget.unselectedColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
