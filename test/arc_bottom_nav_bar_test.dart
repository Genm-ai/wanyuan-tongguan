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

  testWidgets('长按中间圆钮弹出弧形导航，其余页签沿弧排布，点页签直达收起', (tester) async {
    String? picked;
    bool? dramaFullscreen;
    await tester.pumpWidget(
      host(onPicked: (id) => picked = id, onDrama: (f) => dramaFullscreen = f),
    );
    await tester.longPress(find.byKey(const Key('arc_nav_drama_center')));
    await tester.pumpAndSettle();
    // 弧顶心大字 + 弧上页签都在。
    expect(find.byKey(const Key('arc_dial_apex_label')), findsOneWidget);
    // 全部透明不模糊（用户令）：转盘背景无毛玻璃模糊层，
    // 底下页面原样清晰透出。
    expect(find.byType(BackdropFilter), findsNothing);
    // 弧度降低（用户令半圆弧度太高）：纵向压扁成浅弧，
    // 顶心页签离屏底明显低于正半圆时的位置（600 高测试面
    // 正半圆顶心约 y=346，压扁后应落在 y>400 的低处）。
    expect(kArcNavVerticalScale, lessThan(0.7));
    final apexCenter = tester.getCenter(
      find.byKey(const Key('arc_dial_drama')),
    );
    expect(apexCenter.dy, greaterThan(400));
    for (final id in ['drama', 'film', 'actress', 'cloud']) {
      expect(find.byKey(Key('arc_dial_$id')), findsOneWidget, reason: id);
    }
    expect(find.text('点播'), findsOneWidget);

    // 点弧上网盘直达并收起。
    await tester.tap(find.byKey(const Key('arc_dial_cloud')));
    await tester.pumpAndSettle();
    expect(picked, 'cloud');
    expect(find.byKey(const Key('arc_dial_apex_label')), findsNothing);
    expect(dramaFullscreen, isNull);
  });

  testWidgets('弧形导航拖动转动，页面跟着旋转到的页签变化', (tester) async {
    final pickedLog = <String>[];
    await tester.pumpWidget(host(initial: 'film', onPicked: pickedLog.add));
    await tester.longPress(find.byKey(const Key('arc_nav_drama_center')));
    await tester.pumpAndSettle();
    // 当前页点播在顶心。
    expect(
      tester.widget<Text>(find.byKey(const Key('arc_dial_apex_label'))).data,
      '点播',
    );

    // 沿弧向左拖（逆时针）：顶心换到下一个页签演员库，页面实时切。
    final center = tester.getCenter(find.byKey(const Key('arc_dial_film')));
    await tester.dragFrom(
      center + const Offset(120, 40),
      const Offset(-160, 0),
    );
    await tester.pumpAndSettle();
    expect(pickedLog, isNotEmpty);
    expect(
      tester.widget<Text>(find.byKey(const Key('arc_dial_apex_label'))).data,
      isNot('点播'),
    );

    // 点弧外空白收起，页面停在转到的页签。
    await tester.tapAt(const Offset(30, 60));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('arc_dial_apex_label')), findsNothing);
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
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('arc_nav_drama_center'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('arc_dial_apex_label')), findsOneWidget);
    // 向左横拖约两个页签位：顶心从小说转到听书方向，页面跟着切。
    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(pickedLog, isNotEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    // 松手吸附，弧仍开着可继续转/点选，不误触全屏流。
    expect(find.byKey(const Key('arc_dial_apex_label')), findsOneWidget);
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
