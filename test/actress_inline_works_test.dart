// 当前页看女优作品（2026-12-16 用户令：所有视频列表点女优
// 头像不要跳转页面、在当前页面看作品）：
// - 女优库名单/搜索/收藏/网盘墙点头像走同一内嵌覆盖层
//   （名单页 widget 单测基线即卡加载，见 actress_test
//   「列表页显示人物」基线同败，不在此重复钉）；
// - 按名内嵌组件：本地有人出详情作品网格，返回回调宿主；
// - 网盘女优作品页内嵌形态：返回行回调宿主。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_database.dart';
import 'package:fqapp/actress/actress_inline_works.dart';
import 'package:fqapp/actress/actress_json_fallback.dart';
import 'package:fqapp/actress/actress_models.dart';
import 'package:fqapp/cloud_drive/pan_actress_works.dart';
import 'package:fqapp/cloud_drive/pan_media_wall.dart';

import 'actress_fixtures.dart';

Future<(MemoryActressDatabase, int)> _seedDb() async {
  final db = MemoryActressDatabase();
  final person = await db.upsertRosterPerson(
    const RosterPerson(
      source: ActressRosterSourceId.chaoliu,
      sourceId: 'hatano',
      name: '波多野結衣',
      sex: 'female',
    ),
  );
  await db.upsertWorks(person!.localId, [
    const RosterFilm(code: 'MIDA-817', title: '作品一', category: '有码'),
    const RosterFilm(code: 'SSIS-001', title: '作品二', category: '有码'),
  ]);
  return (db, person.localId);
}

void main() {
  testWidgets('按名内嵌：本地有人出作品网格，返回回调宿主、不套 AppBar', (tester) async {
    final (db, _) = await _seedDb();
    final store = LocalStore();
    addTearDown(store.dispose);
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActressInlineWorks(
            name: '波多野結衣',
            repository: FixtureRepository(),
            store: store,
            database: db,
            fallback: ActressJsonFallback(),
            onClose: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('actress-detail-inline')), findsOneWidget);
    expect(find.textContaining('MIDA-817'), findsWidgets);
    expect(find.byType(AppBar), findsNothing);

    await tester.tap(find.byKey(const ValueKey('actress-detail-inline-back')));
    await tester.pump();
    expect(closed, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 61));
  });

  testWidgets('网盘女优作品内嵌：返回行回调宿主', (tester) async {
    var closed = false;
    const person = PanMediaWallEntry(
      itemKey: '115|folder:1',
      providerId: '115',
      itemId: 'folder:1',
      title: '波多野結衣',
      cover: '',
      backdrop: '',
      rating: '',
      year: '',
      categoryId: 'actress',
      identityKey: 'actress:波多野結衣',
      isFolder: true,
      fileName: '波多野結衣',
      atMs: 1,
      scraped: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanActressWorksPage(
            person: person,
            works: const [],
            onTapWork: (_) {},
            embedded: true,
            onClose: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('pan-actress-works-inline')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('pan-actress-works-inline-back')),
    );
    await tester.pump();
    expect(closed, isTrue);
  });
}
