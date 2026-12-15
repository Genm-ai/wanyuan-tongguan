import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import 'editable_bottom_nav_bar.dart';

/// 测试版弧形导航（2026-12-15 用户令，照相机变焦半圆弧形）：
/// 底栏只留三个页签 首页 | 短剧流（中间播放圆钮）| 我的；
/// 长按中间播放圆钮弹出半圆弧形导航，其余全部页签沿弧排布，
/// 弧从手机左边缘拉到右边缘（横向半径=屏宽一半）；不松手
/// 滑动转动，滑到哪个页签页面就实时显示哪个页签，松手半圆
/// 导航消失、停在滑到的页签（2026-12-15 用户令）。鉴权版
/// 不用此栏（仍分组底栏），
/// 测试版其余整树与鉴权版同版覆盖，只差导航。
///
/// 弧上页签（底栏三页签之外的全部）：短剧是短剧区列表，
/// 中间圆钮是短剧全屏流，两入口不混（既定口径）。
const List<String> kArcNavTabIds = <String>[
  'drama',
  'film',
  'actress',
  'cloud',
  'live',
  'novel',
  'comic',
  'listen',
  'library',
];

/// 弧上显示名覆盖（影视在导航里叫「点播」，与分组底栏同口径）。
const Map<String, String> kArcNavLabelOverrides = <String, String>{
  'film': '点播',
};

String arcNavLabel(String id) =>
    kArcNavLabelOverrides[id] ?? bottomNavTabDef(id).label;

/// 每页签专属图标色（2026-12-15 用户令：每个页签加个图标
/// 美化一下）：图标本身沿用底栏页签定义（首页房子/短剧场记板/
/// 点播胶片/演员库人群/网盘云/直播电视/小说书/漫画图册/
/// 听书耳机/书架书柜/我的头像），再给每签一色，弧上与底栏
/// 三签同色认签，顶心光晕最亮。底仍全透明，只染图标与描边。
const Map<String, Color> kArcNavTabColors = <String, Color>{
  'home': Color(0xFFFFB020),
  'drama': Color(0xFFFF4D6D),
  'film': Color(0xFF4DA3FF),
  'actress': Color(0xFFFF7AC6),
  'cloud': Color(0xFF38C8D8),
  'live': Color(0xFFFF7043),
  'novel': Color(0xFF9B7BFF),
  'comic': Color(0xFF4CD07D),
  'listen': Color(0xFF26C6A2),
  'library': Color(0xFFD9A45B),
  'mine': Color(0xFF9FB4CC),
};

Color arcNavTabColor(String id) =>
    kArcNavTabColors[id] ?? const Color(0xFFFFFFFF);

/// 弧的纵向压扁比（2026-12-15 用户令：半圆弧度太高降低）。
/// 横向展开不变，纵向半径只取横向的这个比例，弧变浅变低，
/// 顶心不再顶到屏幕中部。
const double kArcNavVerticalScale = 0.62;

/// 弧的横向半径：屏宽一半，弧线两端正好落在手机左、右边缘
/// （2026-12-15 用户令：弧度至少从手机边缘左边到右边边缘）。
double arcNavRadiusForWidth(double width) => width / 2;

class ArcBottomNavBar extends StatefulWidget {
  const ArcBottomNavBar({
    super.key,
    required this.selectedId,
    required this.selectedColor,
    required this.unselectedColor,
    required this.indicatorColor,
    required this.onSelect,
    this.onSelectDrama,
  });

  final String selectedId;
  final Color selectedColor;
  final Color unselectedColor;
  final Color indicatorColor;
  final ValueChanged<String> onSelect;

  /// 短剧双入口：true=中间圆钮全屏流，false=弧上短剧区列表。
  final ValueChanged<bool>? onSelectDrama;

  @override
  State<ArcBottomNavBar> createState() => _ArcBottomNavBarState();
}

class _ArcBottomNavBarState extends State<ArcBottomNavBar> {
  OverlayEntry? _arcEntry;
  final GlobalKey<_ArcDialState> _dialKey = GlobalKey<_ArcDialState>();

  bool get _arcOpen => _arcEntry != null;

  @override
  void dispose() {
    _arcEntry?.remove();
    _arcEntry = null;
    super.dispose();
  }

  void _selectTab(String id) {
    if (id == 'drama') {
      final handler = widget.onSelectDrama;
      if (handler != null) {
        handler(false);
      } else {
        widget.onSelect('drama');
      }
    } else {
      widget.onSelect(id);
    }
  }

  void _openArc() {
    if (_arcOpen) return;
    final overlay = Overlay.of(context);
    _arcEntry = OverlayEntry(
      builder: (context) => _ArcDial(
        key: _dialKey,
        selectedId: widget.selectedId,
        accent: widget.selectedColor,
        onRotateSelect: _selectTab,
        onPick: (id) {
          _selectTab(id);
          _closeArc();
        },
        onClose: _closeArc,
      ),
    );
    overlay.insert(_arcEntry!);
    if (mounted) setState(() {});
  }

  void _closeArc() {
    _arcEntry?.remove();
    _arcEntry = null;
    if (mounted) setState(() {});
  }

  void _selectCenterDrama() {
    final handler = widget.onSelectDrama;
    if (handler != null) {
      handler(true);
    } else {
      widget.onSelect('drama');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: Row(
        children: [
          Expanded(child: _slot('home')),
          Expanded(child: _centerSlot()),
          Expanded(child: _slot('mine')),
        ],
      ),
    );
  }

  Widget _slot(String id) {
    final def = bottomNavTabDef(id);
    final selected = id == widget.selectedId;
    final color = selected ? widget.selectedColor : widget.unselectedColor;
    return InkWell(
      key: Key('arc_nav_$id'),
      onTap: () {
        _closeArc();
        widget.onSelect(id);
      },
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
              def.icon,
              size: 23,
              color: selected
                  ? arcNavTabColor(id)
                  : arcNavTabColor(id).withValues(alpha: 0.72),
              shadows: selected
                  ? [
                      Shadow(
                        color: arcNavTabColor(id).withValues(alpha: 0.65),
                        blurRadius: 10,
                      ),
                    ]
                  : null,
            ),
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

  /// 中间播放圆钮：点按短剧全屏流，长按弹出弧形导航，
  /// 长按后不松手滑动转动（滑到哪个页签页面就显示哪个），
  /// 松手弧形导航消失、停在滑到的页签。
  Widget _centerSlot() {
    final selected = widget.selectedId == 'drama';
    return GestureDetector(
      key: const Key('arc_nav_drama_center'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        _closeArc();
        _selectCenterDrama();
      },
      onLongPressStart: (_) => _openArc(),
      onLongPressMoveUpdate: (details) =>
          _dialKey.currentState?.rotateByPixels(details.offsetFromOrigin.dx),
      // 松手就消失（用户令）：页面已在滑动中切到顶心页签，
      // 收弧即停在该页，不再吸附后留着等点选。
      onLongPressEnd: (_) => _closeArc(),
      onLongPressCancel: _closeArc,
      child: Semantics(
        button: true,
        label: '短剧流，长按打开弧形导航',
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              key: const Key('arc_nav_drama_center_circle'),
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    arcNavTabColor(
                      'drama',
                    ).withValues(alpha: selected || _arcOpen ? 0.85 : 0.6),
                    const Color(
                      0xFFFF8A3D,
                    ).withValues(alpha: selected || _arcOpen ? 0.85 : 0.6),
                  ],
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.45),
                  width: 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: widget.selectedColor.withValues(alpha: 0.25),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: const Icon(
                LucideIcons.play,
                size: 24,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '短剧流',
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? widget.selectedColor : widget.unselectedColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 半圆弧形转盘：圆心在底栏中间圆钮处，弧横向半径=屏宽一半，
/// 两端落在手机左、右边缘；纵向按 kArcNavVerticalScale 压扁
/// 成浅弧（弧度太高用户令降低），页签沿上半弧排布，弧顶心
/// （正上方）为当前页签，头顶大字显当前页签名（照相机
/// 「广角 13mm」式）。滑动转动、页面实时跟着顶心页签变，
/// 松手转盘消失。
class _ArcDial extends StatefulWidget {
  const _ArcDial({
    super.key,
    required this.selectedId,
    required this.accent,
    required this.onRotateSelect,
    required this.onPick,
    required this.onClose,
  });

  final String selectedId;
  final Color accent;

  /// 转动中顶心页签变化即回调切页（滑到哪个页签显示哪个）。
  final ValueChanged<String> onRotateSelect;

  /// 点弧上页签：切页并收起。
  final ValueChanged<String> onPick;

  /// 松手/点空白：收起转盘，停在已滑到的页签。
  final VoidCallback onClose;

  @override
  State<_ArcDial> createState() => _ArcDialState();
}

class _ArcDialState extends State<_ArcDial> {
  /// 相邻页签在弧上的角度间隔（弧度）。
  static const double _step = 0.42; // ≈24°

  /// 旋转量（页签下标单位，连续值）：整数位即顶心页签。
  late double _rotation;
  int _apexIndex = 0;
  double _longPressBase = 0;
  double? _panLastAngle;

  /// 屏宽（build 时记下）：长按滑动像素换算按屏宽走，弧已
  /// 拉满左右边缘，从中间滑到一侧边缘约转过大半圈页签。
  double _screenWidth = 390;

  @override
  void initState() {
    super.initState();
    final idx = kArcNavTabIds.indexOf(widget.selectedId);
    _rotation = (idx < 0 ? 0 : idx).toDouble();
    _longPressBase = _rotation;
    _apexIndex = _rotation.round();
  }

  void _setRotation(double value) {
    final clamped = value.clamp(0.0, (kArcNavTabIds.length - 1).toDouble());
    if (clamped == _rotation) return;
    setState(() => _rotation = clamped);
    final apex = clamped.round();
    if (apex != _apexIndex) {
      _apexIndex = apex;
      widget.onRotateSelect(kArcNavTabIds[apex]);
    }
  }

  /// 长按圆钮不松手滑动：横移像素换算旋转量。整屏宽约转
  /// 12 个页签位（下限 28 像素一位防小屏过灵），从中间滑到
  /// 一侧边缘能转过大半圈页签；滑到哪个页签页面实时显示
  /// 哪个，松手由父级收弧。
  void rotateByPixels(double dxFromOrigin) {
    final pixelsPerTab = math.max(28.0, _screenWidth / 12);
    _setRotation(_longPressBase - dxFromOrigin / pixelsPerTab);
  }

  // 椭圆弧的参数角：纵向先除压扁比再算角，手指沿浅弧拖的
  // 转动量与页签在弧上的位置对得上。
  double _angleOf(Offset local, Offset center) => math.atan2(
    (local.dy - center.dy) / kArcNavVerticalScale,
    local.dx - center.dx,
  );

  // 沿弧拖动转动：背景与弧上页签同口径（手指压在页签上拖也转）。
  void _panStart(DragStartDetails d, Offset center) {
    _panLastAngle = _angleOf(d.globalPosition, center);
  }

  void _panUpdate(DragUpdateDetails d, Offset center) {
    final angle = _angleOf(d.globalPosition, center);
    final last = _panLastAngle;
    _panLastAngle = angle;
    if (last == null) return;
    var delta = angle - last;
    if (delta > math.pi) delta -= 2 * math.pi;
    if (delta < -math.pi) delta += 2 * math.pi;
    // 沿弧顺时针拖，页签跟着顺时针走，顶心换前一个。
    _setRotation(_rotation - delta / _step);
  }

  // 松手就消失（用户令）：页面已在滑动中切到顶心页签。
  void _panEnd(DragEndDetails d) {
    _panLastAngle = null;
    widget.onClose();
  }

  void _panCancel() {
    _panLastAngle = null;
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // 圆心对准底栏中间圆钮：底栏高 64 + 浮动边距 8，圆钮心
    // 在栏内偏上（44 圆 + 11 字），约距屏底 64。
    _screenWidth = size.width;
    final center = Offset(size.width / 2, size.height - bottomInset - 64);
    // 弧拉满左右边缘：半径=屏宽一半，两端落在 x=0 与 x=屏宽。
    final radius = arcNavRadiusForWidth(size.width);
    final vRadius = radius * kArcNavVerticalScale;
    final apexId = kArcNavTabIds[_apexIndex];

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // 弧外空白：点按收起；拖动也转动（整屏可转），松手消失。
          Positioned.fill(
            child: GestureDetector(
              key: const Key('arc_dial_backdrop'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onClose,
              onPanStart: (d) => _panStart(d, center),
              onPanUpdate: (d) => _panUpdate(d, center),
              onPanEnd: _panEnd,
              onPanCancel: _panCancel,
              // 全部透明（用户令）：不要模糊、不要罩层，底下页面
              // 原样清晰透出，只浮弧线/刻度/页签本身。
              child: const SizedBox.expand(),
            ),
          ),
          // 弧线 + 刻度（照相机变焦弧）。
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _ArcTicksPainter(
                  center: center,
                  radius: radius,
                  vRadius: vRadius,
                  rotation: _rotation,
                  step: _step,
                  accent: widget.accent,
                ),
              ),
            ),
          ),
          // 顶心页签大字（照相机「广角」式）。
          Positioned(
            left: 0,
            right: 0,
            top: center.dy - vRadius - 94,
            child: IgnorePointer(
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: arcNavTabColor(apexId).withValues(alpha: 0.28),
                          border: Border.all(
                            color: arcNavTabColor(apexId),
                            width: 1.4,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: arcNavTabColor(
                                apexId,
                              ).withValues(alpha: 0.55),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: Icon(
                          bottomNavTabDef(apexId).icon,
                          size: 22,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        arcNavLabel(apexId),
                        key: const Key('arc_dial_apex_label'),
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          shadows: [
                            Shadow(blurRadius: 12, color: Colors.black),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '滑动到页签显示页面 · 松手消失',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 沿弧排布的页签。
          for (var i = 0; i < kArcNavTabIds.length; i++)
            _arcItem(i, center, radius, vRadius),
        ],
      ),
    );
  }

  Widget _arcItem(int i, Offset center, double radius, double vRadius) {
    final id = kArcNavTabIds[i];
    final def = bottomNavTabDef(id);
    // 顶心为 -90°，下标差乘间隔沿弧展开。
    final angle = -math.pi / 2 + (i - _rotation) * _step;
    final dist = (i - _rotation).abs();
    // 超出半圆可见范围（约 ±80°）不画。
    if (dist * _step > 1.42) return const SizedBox.shrink();
    final pos = Offset(
      center.dx + radius * math.cos(angle),
      center.dy + vRadius * math.sin(angle),
    );
    final apex = i == _apexIndex;
    final scale = (1.25 - dist * 0.16).clamp(0.72, 1.25);
    final opacity = (1.0 - dist * 0.22).clamp(0.35, 1.0);
    const itemSize = 64.0;
    return Positioned(
      left: pos.dx - itemSize / 2,
      top: pos.dy - itemSize / 2,
      width: itemSize,
      height: itemSize,
      child: Opacity(
        opacity: opacity,
        child: Transform.scale(
          scale: scale,
          child: GestureDetector(
            key: Key('arc_dial_$id'),
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onPick(id),
            onPanStart: (d) => _panStart(d, center),
            onPanUpdate: (d) => _panUpdate(d, center),
            onPanEnd: _panEnd,
            onPanCancel: _panCancel,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    // 全部透明：圆底只染该签专属色的极淡一层
                    // （顶心稍浓+光晕），底下页面仍清晰透出，
                    // 靠彩色图标+同色描边认页签。
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        arcNavTabColor(id).withValues(alpha: apex ? 0.5 : 0.2),
                        arcNavTabColor(
                          id,
                        ).withValues(alpha: apex ? 0.22 : 0.06),
                      ],
                    ),
                    border: Border.all(
                      color: arcNavTabColor(
                        id,
                      ).withValues(alpha: apex ? 1 : 0.65),
                      width: apex ? 1.6 : 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: arcNavTabColor(
                          id,
                        ).withValues(alpha: apex ? 0.6 : 0.28),
                        blurRadius: apex ? 16 : 8,
                      ),
                    ],
                  ),
                  child: Icon(
                    def.icon,
                    size: 21,
                    color: apex ? Colors.white : arcNavTabColor(id),
                    shadows: const [
                      Shadow(blurRadius: 6, color: Colors.black54),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  arcNavLabel(id),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: apex ? FontWeight.w700 : FontWeight.w500,
                    color: apex
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.85),
                    shadows: const [Shadow(blurRadius: 8, color: Colors.black)],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 弧线 + 刻度绘制：主弧线、细刻度随旋转量走、顶心红点标记
/// （照相机变焦弧顶心白点 + 当前刻度高亮）。
class _ArcTicksPainter extends CustomPainter {
  const _ArcTicksPainter({
    required this.center,
    required this.radius,
    required this.vRadius,
    required this.rotation,
    required this.step,
    required this.accent,
  });

  final Offset center;
  final double radius;
  final double vRadius;
  final double rotation;
  final double step;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(
      center: center,
      width: radius * 2,
      height: vRadius * 2,
    );
    // 主弧线（上半弧，纵向压扁的浅弧）。
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = Colors.white.withValues(alpha: 0.85);
    canvas.drawArc(rect, math.pi, math.pi, false, arcPaint);

    // 细刻度：每 1/4 页签间隔一刻，随旋转量平移，营造转盘感；
    // 整页签位刻度更长。
    final tickPaint = Paint()
      ..strokeWidth = 1.2
      ..color = Colors.white.withValues(alpha: 0.55);
    final totalTicks = (kArcNavTabIds.length - 1) * 4;
    for (var t = 0; t <= totalTicks; t++) {
      final angle = -math.pi / 2 + (t / 4 - rotation) * step;
      if ((angle + math.pi / 2).abs() > 1.5) continue;
      final major = t % 4 == 0;
      final tickLen = major ? 12.0 : 7.0;
      canvas.drawLine(
        Offset(
          center.dx + (radius - tickLen) * math.cos(angle),
          center.dy +
              (vRadius - tickLen * kArcNavVerticalScale) * math.sin(angle),
        ),
        Offset(
          center.dx + radius * math.cos(angle),
          center.dy + vRadius * math.sin(angle),
        ),
        tickPaint,
      );
    }

    // 顶心标记点。
    canvas.drawCircle(
      Offset(center.dx, center.dy - vRadius),
      4.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      Offset(center.dx, center.dy - vRadius),
      2.2,
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(_ArcTicksPainter old) =>
      old.center != center ||
      old.radius != radius ||
      old.vRadius != vRadius ||
      old.rotation != rotation ||
      old.accent != accent;
}
