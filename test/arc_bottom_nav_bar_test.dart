import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/widgets/arc_bottom_nav_bar.dart';
import 'package:fqapp/widgets/editable_bottom_nav_bar.dart';

void main() {
  test('弧上页签是底栏三页签之外的全部页签', () {
    expect(kArcNavTabIds, [
      'drama',
      'film',
      'actress',
      'cloud',
      'live',
      'novel',
      'comic',
      'listen',
      'library',
    ]);
    expect(arcNavLabel('film'), '点播');
    expect(arcNavLabel('novel'), '小说');
  });

  test('每页签都有专属图标与图标色（用户令加图标美化）', () {
    const all = ['home', ...kArcNavTabIds, 'mine'];
    final icons = all.map((id) => bottomNavTabDef(id).icon).toSet();
    final colors = all.map(arcNavTabColor).toSet();
    expect(icons.length, all.length, reason: '每签图标不重样');
    expect(colors.length, all.length, reason: '每签图标色不重样');
  });

  /// 长按住中间圆钮打开弧形导航（不松手）：松手弧就消失，
  /// 故打开态断言都须在按住期间做。
  Future<TestGesture> holdArc(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('arc_nav_drama_center'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    return gesture;
  }

  Widget host({
    String initial = 'home',
    void Function(String)? onPicked,
    void Function(bool)? onDrama,
  }) {
    return MaterialApp(
      home: _Host(initial: initial, onPicked: onPicked, onDrama: onDrama),
    );
  }

  testWidgets('底栏三页签：首页短剧流我的，点中间圆钮进全屏流', (tester) async {
    String? picked;
    bool? dramaFullscreen;
    await tester.pumpWidget(
      host(onPicked: (id) => picked = id, onDrama: (f) => dramaFullscreen = f),
    );
    for (final label in ['首页', '短剧流', '我的']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('多媒体'), findsNothing);
    expect(find.text('阅读'), findsNothing);
    expect(tester.getSize(find.byType(ArcBottomNavBar)).height, 64);

    await tester.tap(find.byKey(const Key('arc_nav_drama_center')));
    await tester.pumpAndSettle();
    expect(dramaFullscreen, isTrue);
    expect(picked, isNull);

    await tester.tap(find.byKey(const Key('arc_nav_mine')));
    await tester.pumpAndSettle();
    expect(picked, 'mine');
  });

  test('弧横向半径=屏宽一半，两端落在左右边缘（用户令）', () {
    expect(arcNavRadiusForWidth(390), 195);
    expect(arcNavRadiusForWidth(430), 215);
    // 圆心在屏宽正中，半径半屏宽即左端 x=0、右端 x=屏宽。
    expect(390 / 2 - arcNavRadiusForWidth(390), 0);
    expect(390 / 2 + arcNavRadiusForWidth(390), 390);
  });

  test('360度来回旋转取模绕回（用户令）', () {
    // 顶心下标取模：转过尾绕回头、反向转过头绕回尾。
    expect(arcNavApexIndex(0), 0);
    expect(arcNavApexIndex(8), 8);
    expect(arcNavApexIndex(9), 0);
    expect(arcNavApexIndex(18), 0);
    expect(arcNavApexIndex(-1), 8);
    expect(arcNavApexIndex(-9), 0);
    // 环形差折到半圈内：转一整圈位置不变。
    expect(arcNavWrappedDelta(0, 0), 0);
    expect(arcNavWrappedDelta(0, 9), 0);
    expect(arcNavWrappedDelta(8, 0), -1);
    expect(arcNavWrappedDelta(0, -1), 1);
    expect(arcNavWrappedDelta(4, 0), 4);
  });

  testWidgets('长按弹出贴左右边缘的弧形导航，滑动切页松手消失', (tester) async {
    // 手机尺寸面：弧半径=195 贴左右边，纵向压扁后顶心仍低。
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? picked;
    bool? dramaFullscreen;
    await tester.pumpWidget(
      host(onPicked: (id) => picked = id, onDrama: (f) => dramaFullscreen = f),
    );
    final gesture = await holdArc(tester);
    // 图标上方不显页签大字（用户令），弧上页签在。
    expect(find.byKey(const Key('arc_dial_apex_label')), findsNothing);
    expect(find.byKey(const Key('arc_dial_drama')), findsOneWidget);
    // 全部透明不模糊（用户令）：转盘背景无毛玻璃模糊层，
    // 底下页面原样清晰透出。
    expect(find.byType(BackdropFilter), findsNothing);
    // 弧度降低（用户令半圆弧度太高）：纵向压扁成浅弧，
    // 顶心离屏底约 64+195*0.62≈185，844 高面上 y≈659，
    // 明显低于正半圆（y≈585）的位置。
    expect(kArcNavVerticalScale, lessThan(0.7));
    final apexCenter = tester.getCenter(
      find.byKey(const Key('arc_dial_drama')),
    );
    expect(apexCenter.dy, greaterThan(620));
    expect(apexCenter.dx, closeTo(195, 1));
    for (final id in ['drama', 'film', 'actress', 'cloud']) {
      expect(find.byKey(Key('arc_dial_$id')), findsOneWidget, reason: id);
    }
    expect(find.text('点播'), findsOneWidget);

    // 不松手向左滑约三个页签位：滑到网盘，页面实时显示网盘，
    // 弧还在；松手弧消失、停在网盘页，不误触全屏流。
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(picked, 'cloud');
    expect(find.text('page:cloud'), findsOneWidget);
    expect(find.byKey(const Key('arc_dial_cloud')), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('arc_dial_cloud')), findsNothing);
    expect(find.text('page:cloud'), findsOneWidget);
    expect(dramaFullscreen, isNull);
  });

  test('页签名称内圈几何：中心朝圆心内收、转角沿弧切线（用户令）', () {
    const center = Offset(195, 780);
    const iconPos = Offset(195, 780 - 195 * kArcNavVerticalScale);
    final label = arcNavInnerLabelCenter(center, iconPos);
    expect((label - center).distance, lessThan((iconPos - center).distance));
    expect((iconPos - label).distance, closeTo(kArcNavLabelInnerOffset, 0.001));
    expect(label.dy, greaterThan(iconPos.dy), reason: '顶心名称在图标下方内侧');
    // 转角沿切线：顶心水平，两侧渐转竖排且不倒置。
    expect(arcNavLabelRotation(-math.pi / 2, 195, 121), closeTo(0, 0.001));
    expect(arcNavLabelRotation(0, 195, 121).abs(), closeTo(math.pi / 2, 0.001));
    expect(
      arcNavLabelRotation(math.pi, 195, 121).abs(),
      closeTo(math.pi / 2, 0.001),
    );
    for (var a = -math.pi; a <= 0; a += 0.1) {
      expect(
        arcNavLabelRotation(a, 195, 121).abs(),
        lessThanOrEqualTo(math.pi / 2),
      );
    }
  });

  testWidgets('页签名称按弧度排在内圈、外圈无名称（用户令）', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(host());
    final gesture = await holdArc(tester);
    // 圆心在底栏中间圆钮处：(195, 844-64)。
    const center = Offset(195, 780);
    for (final id in ['drama', 'film', 'actress', 'cloud']) {
      final iconCenter = tester.getCenter(find.byKey(Key('arc_dial_$id')));
      final labelFinder = find.byKey(Key('arc_dial_label_$id'));
      expect(labelFinder, findsOneWidget, reason: id);
      final labelCenter = tester.getCenter(labelFinder);
      expect(
        (labelCenter - center).distance,
        lessThan((iconCenter - center).distance),
        reason: '$id 名称在图标内侧内圈',
      );
      // 名称只出现一份（内圈那份），外圈不另显。
      expect(find.text(arcNavLabel(id)), findsOneWidget, reason: id);
    }
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('弧形导航滑动到哪个页签页面就显示哪个，松手消失', (tester) async {
    final pickedLog = <String>[];
    await tester.pumpWidget(host(initial: 'film', onPicked: pickedLog.add));
    final gesture = await holdArc(tester);
    // 当前页点播在顶心，图标上方无大字。
    expect(find.byKey(const Key('arc_dial_apex_label')), findsNothing);
    expect(find.text('page:film'), findsOneWidget);

    // 不松手向左滑：顶心换页签，页面实时跟着显示，弧还在。
    await gesture.moveBy(const Offset(-90, 0));
    await tester.pump();
    expect(pickedLog, isNotEmpty);
    expect(pickedLog.last, isNot('film'));
    expect(find.text('page:film'), findsNothing);
    expect(find.byKey(Key('arc_dial_${pickedLog.last}')), findsOneWidget);

    // 松手半圆导航消失，页面停在滑到的页签。
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(Key('arc_dial_${pickedLog.last}')), findsNothing);
    expect(find.text('page:${pickedLog.last}'), findsOneWidget);
  });

  testWidgets('长按不松手横拖转动弧形导航', (tester) async {
    final pickedLog = <String>[];
    bool? dramaFullscreen;
    await tester.pumpWidget(
      host(
        initial: 'novel',
        onPicked: pickedLog.add,
        onDrama: (f) => dramaFullscreen = f,
      ),
    );
    final gesture = await holdArc(tester);
    expect(find.byKey(const Key('arc_dial_novel')), findsOneWidget);
    // 向左滑：顶心从小说往后转，页面跟着切。
    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(pickedLog, isNotEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    // 松手弧消失、停在滑到的页签，不误触全屏流。
    expect(find.byKey(Key('arc_dial_${pickedLog.last}')), findsNothing);
    expect(find.text('page:${pickedLog.last}'), findsOneWidget);
    expect(dramaFullscreen, isNull);
  });
  testWidgets('360度来回滑动旋转：转过头尾绕回、反向滑转回', (tester) async {
    final pickedLog = <String>[];
    await tester.pumpWidget(host(initial: 'drama', onPicked: pickedLog.add));
    final gesture = await holdArc(tester);
    // 默认面宽 800，约 66.7 像素一位。向右滑一位：从头
    // （短剧）反向转过头，绕回尾（书架），不顶头卡住。
    await gesture.moveBy(const Offset(70, 0));
    await tester.pump();
    expect(pickedLog.last, 'library');
    expect(find.text('page:library'), findsOneWidget);
    // 来回：向左滑回原点，顶心转回短剧。
    await gesture.moveBy(const Offset(-70, 0));
    await tester.pump();
    expect(find.text('page:drama'), findsOneWidget);
    // 一直向左滑一整圈（9 位，分步滑模拟真手）：绕回短剧，
    // 途中页签逐个过。
    for (var i = 0; i < 9; i++) {
      await gesture.moveBy(const Offset(-67, 0));
      await tester.pump();
    }
    expect(find.text('page:drama'), findsOneWidget);
    expect(pickedLog, containsAll(['film', 'cloud', 'library']));
    // 再向右滑两位反向转：顶心退到听书。
    await gesture.moveBy(const Offset(140, 0));
    await tester.pump();
    expect(pickedLog.last, 'listen');
    expect(find.text('page:listen'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('arc_dial_listen')), findsNothing);
    expect(find.text('page:listen'), findsOneWidget);
  });
}

class _Host extends StatefulWidget {
  const _Host({required this.initial, this.onPicked, this.onDrama});

  final String initial;
  final void Function(String)? onPicked;
  final void Function(bool)? onDrama;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String _selected = widget.initial;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(child: Text('page:$_selected')),
      bottomNavigationBar: ArcBottomNavBar(
        selectedId: _selected,
        selectedColor: Colors.red,
        unselectedColor: Colors.grey,
        indicatorColor: Colors.red.withValues(alpha: 0.2),
        onSelect: (id) {
          setState(() => _selected = id);
          widget.onPicked?.call(id);
        },
        onSelectDrama: (fullscreen) {
          setState(() => _selected = 'drama');
          widget.onDrama?.call(fullscreen);
        },
      ),
    );
  }
}
