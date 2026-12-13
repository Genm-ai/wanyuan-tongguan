import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_neon.dart';
import 'package:fqapp/services/bottom_nav_prefs.dart';
import 'package:fqapp/widgets/series_detail/moyi_detail_theme.dart';

void main() {
  testWidgets('详情背景全透明：中性黑底、无主题色罩、上部透出', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MoyiDetailBackground(imageUrl: '', child: SizedBox.expand()),
      ),
    );
    final boxes = tester.widgetList<ColoredBox>(find.byType(ColoredBox));
    expect(boxes.any((b) => b.color == Colors.black), isTrue);
    final decorated = tester.widgetList<DecoratedBox>(
      find.byType(DecoratedBox),
    );
    for (final d in decorated) {
      final decoration = d.decoration as BoxDecoration;
      final gradient = decoration.gradient as LinearGradient?;
      if (gradient == null) continue;
      // 只许透明→中性黑，不许主题红/紫罩层。
      expect(gradient.colors.first, Colors.transparent);
      for (final c in gradient.colors) {
        expect(c.r, c.g);
        expect(c.g, c.b);
      }
    }
  });

  testWidgets('详情胶囊半透明黑底白描边，不跟主题', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActressNeonPill(
            label: '有码类别',
            selected: false,
            detailTransparent: true,
            onTap: () {},
          ),
        ),
      ),
    );
    final container = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.gradient, isNull);
    expect(decoration.color, Colors.black.withValues(alpha: .45));
    expect((decoration.border! as Border).top.color, Colors.white24);
  });

  test('开18演员库必显：覆盖装隐藏残留不吞，关18隐藏', () {
    const state = BottomNavState(
      order: kBottomNavDefaultOrder,
      hidden: {'actress'},
    );
    expect(
      bottomNavVisibleIdsFor(state, adultEnabled: true),
      contains('actress'),
    );
    expect(
      bottomNavVisibleIdsFor(state, adultEnabled: false),
      isNot(contains('actress')),
    );
  });
}
