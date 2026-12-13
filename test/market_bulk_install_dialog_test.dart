import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/widgets/mine/plugin_market_xp.dart';

/// 一键安装改成「后台跑、装完弹窗」之后的结果窗（2026-12-08 用户令）。
///
/// 这里只钉结果窗说的话与可点的按钮：
/// - 全部成功：说清装了几个、新增几个站点，只有「知道了」；
/// - 有失败：列出没装上的名字，并给一颗「重试没装上的」，点了 pop(true)。
void main() {
  Widget host(Widget child) => MaterialApp(
    home: Scaffold(backgroundColor: Colors.black, body: Center(child: child)),
  );

  testWidgets('all installed: counts plus a single dismiss button', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const MarketBulkInstallResultDialog(
          summary: MarketBulkInstallSummary(
            ok: 3,
            failed: <String>[],
            addedSites: 161,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('装好 3 个插件'), findsOneWidget);
    expect(find.textContaining('新增 161 个内置站点'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
    expect(find.text('重试没装上的'), findsNothing);
  });

  testWidgets('with failures: names are listed and retry pops true', (
    tester,
  ) async {
    late bool? popResult;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  popResult = await showDialog<bool>(
                    context: context,
                    builder: (_) => const MarketBulkInstallResultDialog(
                      summary: MarketBulkInstallSummary(
                        ok: 2,
                        failed: <String>['影视站点合集', '听书包'],
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.textContaining('装好 2 个插件'), findsOneWidget);
    expect(find.textContaining('没装上 2 个'), findsOneWidget);
    expect(find.textContaining('影视站点合集'), findsOneWidget);
    expect(find.textContaining('听书包'), findsOneWidget);

    await tester.tap(find.text('重试没装上的'));
    await tester.pumpAndSettle();
    expect(popResult, isTrue);

    // 关掉之后不残留。
    expect(find.textContaining('装好 2 个插件'), findsNothing);
  });

  testWidgets('failure list is capped so the window stays readable', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const MarketBulkInstallResultDialog(
          summary: MarketBulkInstallSummary(
            ok: 0,
            failed: <String>['a', 'b', 'c', 'd', 'e', 'f', 'g'],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 只列前六个，其余用「等」收口，不把窗口撑爆。
    expect(find.textContaining('没装上：f'), findsOneWidget);
    expect(find.textContaining('没装上：g'), findsNothing);
    expect(find.textContaining('等 7 个没装上'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
  });

  testWidgets('failure reason is shown next to the name', (tester) async {
    await tester.pumpWidget(
      host(
        const MarketBulkInstallResultDialog(
          summary: MarketBulkInstallSummary(
            ok: 0,
            failed: <String>['🔞AV兄弟无码'],
            failedReasons: <String>['装不上：未解析到任何频道'],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('AV兄弟无码'), findsOneWidget);
    expect(find.textContaining('未解析到任何频道'), findsOneWidget);
  });
}
