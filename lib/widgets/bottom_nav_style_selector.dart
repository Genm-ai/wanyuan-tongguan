import 'dart:async';

import 'package:flutter/material.dart';

import '../services/bottom_nav_prefs.dart';

/// 导航样式切换（2026-12-16 用户令：鉴权版也要支持切换）。
///
/// 分组导航与弧形导航双版都能选：鉴权版默认分组、测试版默认
/// 弧形，切了落盘、当场换底栏不用重启。底部导航管理页与插件
/// 市场内核区共用这一件，免得两处口径漂移。
class BottomNavStyleSelector extends StatelessWidget {
  const BottomNavStyleSelector({super.key, this.prefs, this.compact = false});

  /// 可注入（测试用）；缺省用全局单例。
  final BottomNavPrefs? prefs;

  /// 紧凑形态（插件市场内核区）：只摆两颗切换钮，不带说明行。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final prefs = this.prefs ?? BottomNavPrefs.instance;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        final current = prefs.style;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                for (final style in BottomNavStyle.values) ...[
                  if (style != BottomNavStyle.values.first)
                    const SizedBox(width: 8),
                  Expanded(
                    child: _StyleButton(
                      style: style,
                      selected: style == current,
                      compact: compact,
                      onTap: () => unawaited(prefs.setStyle(style)),
                    ),
                  ),
                ],
              ],
            ),
            if (!compact) ...[
              const SizedBox(height: 8),
              Text(
                '当前：${current.label} · ${current.description}。'
                '切换当场生效，不用重启。',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.55),
                  height: 1.45,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _StyleButton extends StatelessWidget {
  const _StyleButton({
    required this.style,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final BottomNavStyle style;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: selected
          ? accent.withValues(alpha: 0.22)
          : Colors.white.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected
              ? accent.withValues(alpha: 0.75)
              : Colors.white.withValues(alpha: 0.16),
          width: selected ? 1.2 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 10,
            vertical: compact ? 8 : 12,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                style == BottomNavStyle.arc
                    ? Icons.swipe_up_alt_outlined
                    : Icons.view_column_outlined,
                size: 17,
                color: selected ? accent : Colors.white70,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  style.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 12 : 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? Colors.white : Colors.white70,
                  ),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 4),
                Icon(Icons.check_circle, size: 15, color: accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
