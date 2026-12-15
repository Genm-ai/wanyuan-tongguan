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
    // 弧顶心大字 + 弧上页签都在。
    expect(find.byKey(const Key('arc_dial_apex_label')), findsOneWidget);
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
    expect(find.byKey(const Key('arc_dial_apex_label')), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('arc_dial_apex_label')), findsNothing);
    expect(find.text('page:cloud'), findsOneWidget);
    expect(dramaFullscreen, isNull);
  });

  testWidgets('弧形导航滑动到哪个页签页面就显示哪个，松手消失', (tester) async {
    final pickedLog = <String>[];
    await tester.pumpWidget(host(initial: 'film', onPicked: pickedLog.add));
    final gesture = await holdArc(tester);
    // 当前页点播在顶心。
    expect(
      tester.widget<Text>(find.byKey(const Key('arc_dial_apex_label'))).data,
      '点播',
    );
    expect(find.text('page:film'), findsOneWidget);

    // 不松手向左滑：顶心换页签，页面实时跟着显示，弧还在。
    await gesture.moveBy(const Offset(-90, 0));
    await tester.pump();
    expect(pickedLog, isNotEmpty);
    expect(
      tester.widget<Text>(find.byKey(const Key('arc_dial_apex_label'))).data,
      isNot('点播'),
    );
    expect(find.text('page:film'), findsNothing);
    expect(find.byKey(const Key('arc_dial_apex_label')), findsOneWidget);

    // 松手半圆导航消失，页面停在滑到的页签。
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('arc_dial_apex_label')), findsNothing);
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
    expect(find.byKey(const Key('arc_dial_apex_label')), findsOneWidget);
    // 向左滑：顶心从小说往后转，页面跟着切。
    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(pickedLog, isNotEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    // 松手弧消失、停在滑到的页签，不误触全屏流。
    expect(find.byKey(const Key('arc_dial_apex_label')), findsNothing);
    expect(find.text('page:${pickedLog.last}'), findsOneWidget);
    expect(dramaFullscreen, isNull);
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
