import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import 'editable_bottom_nav_bar.dart';

/// 测试版弧形导航（2026-12-15 用户令，照相机变焦半圆弧形）：
/// 底栏只留三个页签 首页 | 短剧流（中间播放圆钮）| 我的；
/// 长按中间播放圆钮弹出半圆弧形导航，其余全部页签沿弧排布，
/// 弧两端与底导航栏左右两边齐（不靠手机屏幕边缘）；取消
/// 松手消失：松手弧形导航留着，手动滑动弧/页签转动选页签，
/// 滑到哪个页签页面就实时显示哪个页签，松手吸附顶心、弧
/// 不消失，点页签直达收起、点空白收起（2026-12-15 用户令）。支持
/// 360 度来回滑动旋转：转过头尾自动绕回、一直转一直换页签，
/// 反向滑即反向转回（2026-12-15 用户令）。图标上方不显
/// 页签大字（2026-12-15 用户令）；页签名称按弧度排在
/// 内圈（图标内侧朝圆心方向、沿弧切线转角），外圈不
/// 显示名称（2026-12-15 用户令）。鉴权版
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

/// 弧的纵向压扁比（2026-12-15 用户令：半圆弧度太高降低，
/// 后令两边弧度稍微圆一点）。纵向半径取横向的这个比例：
/// 比此前 0.62 稍圆、两侧弧线更圆润，顶心仍不顶到屏幕中部。
const double kArcNavVerticalScale = 0.74;

/// 弧两端与底导航栏左右两边的对齐内缩（2026-12-15 用户令：
/// 不用靠手机屏幕边缘、与导航栏两边齐即可）。浮动胶囊底栏
/// 左右各留白 16，弧端就落在导航栏两边正上方。
const double kArcNavSideInset = 16;

/// 弧的横向半径：(屏宽 - 两侧内缩) 一半，弧线两端与底
/// 导航栏左右两边齐，不贴手机屏幕边缘。
double arcNavRadiusForWidth(
  double width, {
  double sideInset = kArcNavSideInset,
}) => math.max(0, (width - sideInset * 2) / 2);

/// 360 度循环：页签下标与旋转量的环形差，折到半圈内
/// （-页签数/2, 页签数/2]。旋转量无界累积（来回滑多少圈
/// 都行），页签位置只看环形差，转过头尾自动从另一侧绕回。
double arcNavWrappedDelta(double index, double rotation) {
  final n = kArcNavTabIds.length.toDouble();
  var d = (index - rotation) % n;
  if (d > n / 2) d -= n;
  return d;
}

/// 旋转量对应的顶心页签下标（360 度取模，负向转也绕回）。
int arcNavApexIndex(double rotation) => rotation.round() % kArcNavTabIds.length;

/// 页签名称内圈偏移（2026-12-15 用户令：名称按弧度显示
/// 在内圈、外圈不显示）：名称中心沿圆心方向比图标中心
/// 内收这么多像素，排在图标内侧的内圈上。
const double kArcNavLabelInnerOffset = 38;

/// 名称中心：图标中心朝圆心内收 [kArcNavLabelInnerOffset]，
/// 恒比图标更靠近圆心（内圈），外圈不出现名称。
Offset arcNavInnerLabelCenter(Offset center, Offset iconPos) {
  final delta = iconPos - center;
  final dist = delta.distance;
  if (dist == 0) return iconPos;
  return iconPos - delta / dist * kArcNavLabelInnerOffset;
}

/// 名称转角：沿椭圆弧切线排（按弧度显示），归一到
/// [-90°, 90°] 保证字不倒置。顶心处为 0（水平），
/// 两侧渐转竖排跟弧走。
double arcNavLabelRotation(double angle, double radius, double vRadius) {
  var rotation = math.atan2(
    vRadius * math.cos(angle),
    -radius * math.sin(angle),
  );
  while (rotation > math.pi / 2) {
    rotation -= math.pi;
  }
  while (rotation <= -math.pi / 2) {
    rotation += math.pi;
  }
  return rotation;
}

class ArcBottomNavBar extends StatefulWidget {
  const ArcBottomNavBar({
    super.key,
    required this.selectedId,
    required this.selectedColor,
    required this.unselectedColor,
    required this.indicatorColor,
    required this.onSelect,
    this.onSelectDrama,
    this.arcSideInset = kArcNavSideInset,
  });

  final String selectedId;
  final Color selectedColor;
  final Color unselectedColor;
  final Color indicatorColor;
  final ValueChanged<String> onSelect;

  /// 短剧双入口：true=中间圆钮全屏流，false=弧上短剧区列表。
  final ValueChanged<bool>? onSelectDrama;

  /// 弧两端内缩：与底导航栏左右两边齐（浮动栏 16、通栏 0）。
  final double arcSideInset;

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
        sideInset: widget.arcSideInset,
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

  /// 中间播放圆钮：点按短剧全屏流，长按弹出弧形导航；
  /// 长按滑动可转动，松手弧形导航不消失（取消松手消失），
  /// 之后手动滑动弧/页签选页签，点页签或点空白才收起。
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
      // 取消松手消失（用户令）：松手弧留着、吸附到顶心页签，
      // 改手动滑动弧/页签继续选，点页签/点空白才收起。
      onLongPressEnd: (_) => _dialKey.currentState?.snapToApex(),
      onLongPressCancel: () => _dialKey.currentState?.snapToApex(),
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

/// 半圆弧形转盘：圆心在底栏中间圆钮处，弧两端与底导航栏
/// 左右两边齐（不靠手机屏幕边缘）；纵向按
/// kArcNavVerticalScale 压扁成浅弧、两侧稍圆，页签沿上半弧
/// 排布，弧顶心（正上方）为当前页签。360 度来回手动滑动
/// 旋转、转过头尾绕回，页面实时跟着顶心页签变；取消松手
/// 消失，松手吸附顶心、转盘留着手动继续滑，点页签直达
/// 收起、点空白收起。图标上方不显大字，
/// 页签名称按弧度排在内圈（图标内侧朝圆心），外圈无名称。
class _ArcDial extends StatefulWidget {
  const _ArcDial({
    super.key,
    required this.selectedId,
    required this.accent,
    required this.sideInset,
    required this.onRotateSelect,
    required this.onPick,
    required this.onClose,
  });

  final String selectedId;
  final Color accent;

  /// 弧两端内缩，与底导航栏左右两边齐。
  final double sideInset;

  /// 转动中顶心页签变化即回调切页（滑到哪个页签显示哪个）。
  final ValueChanged<String> onRotateSelect;

  /// 点弧上页签：切页并收起。
  final ValueChanged<String> onPick;

  /// 点空白：收起转盘，停在已滑到的页签（松手不收起）。
  final VoidCallback onClose;

  @override
  State<_ArcDial> createState() => _ArcDialState();
}

class _ArcDialState extends State<_ArcDial> {
  /// 相邻页签在弧上的角度间隔（弧度）。
  static const double _step = 0.42; // ≈24°

  /// 旋转量（页签下标单位，连续值，无界累积）：整数位即顶心
  /// 页签，360 度循环取模，来回滑多少圈都不顶头。
  late double _rotation;
  int _apexIndex = 0;
  double _longPressBase = 0;
  double? _panLastAngle;

  /// 屏宽（build 时记下）：长按滑动像素换算按屏宽走，
  /// 从中间滑到导航栏一侧约转过大半圈页签。
  double _screenWidth = 390;

  @override
  void initState() {
    super.initState();
    final idx = kArcNavTabIds.indexOf(widget.selectedId);
    _rotation = (idx < 0 ? 0 : idx).toDouble();
    _longPressBase = _rotation;
    _apexIndex = arcNavApexIndex(_rotation);
  }

  void _setRotation(double value) {
    // 360 度来回转：不钳制旋转量，转过头尾取模绕回，
    // 反向滑动即反向转回，永不顶头卡住。
    if (value == _rotation) return;
    setState(() => _rotation = value);
    final apex = arcNavApexIndex(value);
    if (apex != _apexIndex) {
      _apexIndex = apex;
      widget.onRotateSelect(kArcNavTabIds[apex]);
    }
  }

  /// 长按圆钮滑动：横移像素换算旋转量。整屏宽约转
  /// 12 个页签位（下限 28 像素一位防小屏过灵），从中间滑到
  /// 导航栏一侧能转过大半圈页签；滑到哪个页签页面实时显示
  /// 哪个，松手不消失、吸附顶心后手动滑动继续选。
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

  /// 松手吸附到最近顶心页签，弧不消失（取消松手消失，
  /// 改手动滑动选择页签）：页面已在滑动中切到顶心页签，
  /// 吸附后顶心页签居中，手动再滑继续转。
  void snapToApex() {
    _panLastAngle = null;
    _setRotation(_rotation.roundToDouble());
    _longPressBase = _rotation;
  }

  void _panEnd(DragEndDetails d) => snapToApex();

  void _panCancel() => snapToApex();

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // 圆心对准底栏中间圆钮：底栏高 64 + 浮动边距 8，圆钮心
    // 在栏内偏上（44 圆 + 11 字），约距屏底 64。
    _screenWidth = size.width;
    final center = Offset(size.width / 2, size.height - bottomInset - 64);
    // 弧两端与导航栏两边齐：半径=(屏宽-两侧内缩)/2，
    // 两端落在 x=内缩 与 x=屏宽-内缩，不靠手机屏幕边缘。
    final radius = arcNavRadiusForWidth(
      size.width,
      sideInset: widget.sideInset,
    );
    final vRadius = radius * kArcNavVerticalScale;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // 弧外空白：点按收起；手动拖动转动选页签，松手不消失。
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
          // 图标上方不显页签大字（用户令）；页签名称按弧度
          // 排在内圈（图标内侧朝圆心、沿切线转角），外圈
          // 不显示名称。顶心靠放大+光晕认当前页签。
          for (var i = 0; i < kArcNavTabIds.length; i++)
            ..._arcItem(i, center, radius, vRadius),
        ],
      ),
    );
  }

  List<Widget> _arcItem(int i, Offset center, double radius, double vRadius) {
    final id = kArcNavTabIds[i];
    final def = bottomNavTabDef(id);
    // 顶心为 -90°，环形下标差乘间隔沿弧展开（360 度循环，
    // 转出可见区的页签从另一侧绕回来）。
    final delta = arcNavWrappedDelta(i.toDouble(), _rotation);
    final angle = -math.pi / 2 + delta * _step;
    final dist = delta.abs();
    // 超出半圆可见范围（约 ±80°）不画。
    if (dist * _step > 1.42) return const [];
    final pos = Offset(
      center.dx + radius * math.cos(angle),
      center.dy + vRadius * math.sin(angle),
    );
    final apex = i == _apexIndex;
    final scale = (1.25 - dist * 0.16).clamp(0.72, 1.25);
    final opacity = (1.0 - dist * 0.22).clamp(0.35, 1.0);
    const itemSize = 64.0;
    final labelPos = arcNavInnerLabelCenter(center, pos);
    const labelWidth = 72.0;
    const labelHeight = 20.0;
    return [
      Positioned(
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
              child: Center(
                child: Container(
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
              ),
            ),
          ),
        ),
      ),
      // 名称内圈（用户令）：中心朝圆心内收、沿弧切线转角，
      // 外圈不出现名称；不挡手势（点选/拖转走图标与背景）。
      Positioned(
        left: labelPos.dx - labelWidth / 2,
        top: labelPos.dy - labelHeight / 2,
        width: labelWidth,
        height: labelHeight,
        child: IgnorePointer(
          child: Opacity(
            opacity: opacity,
            child: Transform.rotate(
              angle: arcNavLabelRotation(angle, radius, vRadius),
              child: Transform.scale(
                scale: scale,
                child: Text(
                  arcNavLabel(id),
                  key: Key('arc_dial_label_$id'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: apex ? FontWeight.w700 : FontWeight.w500,
                    color: apex
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.85),
                    shadows: const [Shadow(blurRadius: 8, color: Colors.black)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ];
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
    // 刻度同 360 度循环：一整圈页签位刻度，环形差定位，
    // 转多少圈刻度都跟着绕。
    final totalTicks = kArcNavTabIds.length * 4;
    for (var t = 0; t < totalTicks; t++) {
      final angle = -math.pi / 2 + arcNavWrappedDelta(t / 4, rotation) * step;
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
