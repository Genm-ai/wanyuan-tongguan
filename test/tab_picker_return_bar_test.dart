import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/widgets/tab_picker_return_bar.dart';

void main() {
  const ids = [
    'home',
    'novel',
    'drama',
    'film',
    'comic',
    'listen',
    'cloud',
    'mine',
  ];

  Widget host(ValueChanged<String> onSelect, {bool compact = false}) {
    return MaterialApp(
      home: Scaffold(
        body: TabPickerReturnBar(
          currentId: 'novel',
          tabIds: ids,
          onSelect: onSelect,
          compact: compact,
        ),
      ),
    );
  }

  testWidgets('返回选择页签：条显当前区，点开面板选影视回调', (tester) async {
    String? picked;
    await tester.pumpWidget(host((id) => picked = id));
    expect(find.text('返回选择页签'), findsOneWidget);
    expect(find.text('当前：小说'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tab_picker_return')));
    await tester.pumpAndSettle();
    expect(find.text('选择页签'), findsOneWidget);
    for (final id in ids) {
      expect(find.byKey(Key('tab_picker_cell_$id')), findsOneWidget);
    }

    await tester.tap(find.byKey(const Key('tab_picker_cell_film')));
    await tester.pumpAndSettle();
    expect(picked, 'film');
    expect(find.text('选择页签'), findsNothing);
  });

  testWidgets('面板选当前区不回调（不重复切页）', (tester) async {
    var calls = 0;
    await tester.pumpWidget(host((_) => calls++));
    await tester.tap(find.byKey(const Key('tab_picker_return')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab_picker_cell_novel')));
    await tester.pumpAndSettle();
    expect(calls, 0);
  });

  testWidgets('紧凑悬浮形态（短剧）同样能选页签', (tester) async {
    String? picked;
    await tester.pumpWidget(host((id) => picked = id, compact: true));
    expect(find.text('当前：小说'), findsNothing);
    await tester.tap(find.byKey(const Key('tab_picker_return')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab_picker_cell_cloud')));
    await tester.pumpAndSettle();
    expect(picked, 'cloud');
  });
}
