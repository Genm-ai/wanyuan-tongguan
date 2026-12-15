import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_db_import.dart';
import 'package:fqapp/actress/actress_db_kind.dart';
import 'package:fqapp/actress/actress_db_source.dart';
import 'package:fqapp/actress/actress_library_version.dart';
import 'package:fqapp/actress/import_job_service.dart';
import 'package:fqapp/actress/whos_local_library.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 数据库加载完立即更新显示（2026-12-15 用户报：加载完没有
/// 立即加载出来、小退重进才好）回归：
/// 1. .db 导入的激活通知（revision）必须排在建名单索引/
///    登记分类之后——通知是「库已就绪」信号，先发会让页面
///    在半成品库上首查超时/空态，导完又没第二声。
/// 2. 统一导入收尾（主连接重读后）必须再发一轮最终就绪
///    通知，页面必然按成品库重查。
/// 3. WhosLocalLibrary 加载过一次后 resetForReload 必须真
///    重跑加载（没库时内置索引顶上的模式不许钉死，库加载
///    完作品流要换新库）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String importedDb;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('immediate_refresh_');
    importedDb = '${tempDir.path}/actress/imported.db';
    Directory('${tempDir.path}/actress').createSync(recursive: true);
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ActressDbSource fakeSource() => ActressDbSource(
    externalPath: () async => '${tempDir.path}/external.db',
    importedPath: () async => importedDb,
    worksCounter: (_) async => 42,
    isIOS: () => false,
  );

  ActressDbImportService fakeService(ActressDbSource source) =>
      ActressDbImportService(
        source: source,
        dbValidator: (_) async =>
            const ActressDbValidation(ok: true, works: 42),
        dbVersionChecker: (_) async => (
          info: const ActressLibraryVersionInfo(libraryVersion: '20261215test'),
          error: null,
        ),
        // 登记分类开库在测试里必失败（无真 sqflite）：走
        // 警告路，不挡激活，与生产建不上同口径。
        magnetDbOpener: (_) async => throw StateError('no sqflite in test'),
      );

  File writeFakeDb(String name) {
    final file = File('${tempDir.path}/$name');
    file.writeAsBytesSync([...actressDbSqliteMagicBytes, ...'fake'.codeUnits]);
    return file;
  }

  test('.db 导入激活通知排在建索引/登记分类之后', () async {
    final source = fakeSource();
    final events = <String>[];
    source.revision.addListener(() => events.add('revision'));
    final outcome = await fakeService(source).importLocalFile(
      localPath: writeFakeDb('picked.db').path,
      closeDatabase: () async {},
      onProgress: (p) => events.add(p.phase),
    );
    expect(outcome.ok, isTrue, reason: '${outcome.error}');
    final revisionAt = events.indexOf('revision');
    expect(revisionAt, greaterThanOrEqualTo(0), reason: '$events');
    expect(
      events.indexWhere((e) => e.contains('建女优名单索引')),
      lessThan(revisionAt),
      reason: '建索引必须在激活通知之前：$events',
    );
    expect(
      events.indexWhere((e) => e.contains('登记分类')),
      lessThan(revisionAt),
      reason: '登记分类必须在激活通知之前：$events',
    );
  });

  test('统一导入收尾在重读后发最终就绪通知', () async {
    final source = fakeSource();
    var revisionAtHook = -1;
    final dispatch = UnifiedImportDispatch(
      source: source,
      importService: fakeService(source),
      siteLibrary: SiteLibraryService(),
      onLibraryChanged: () async {
        revisionAtHook = source.revision.value;
      },
    );
    final outcome = await dispatch.run(
      path: writeFakeDb('picked2.db').path,
      sourceName: 'picked2.db',
      deleteAfter: false,
      onProgress: (_) {},
      isCancelled: () => false,
    );
    expect(outcome.ok, isTrue, reason: '${outcome.error}');
    expect(revisionAtHook, greaterThanOrEqualTo(0));
    expect(
      source.revision.value,
      greaterThan(revisionAtHook),
      reason: '重读落定后必须再 bump revision，页面才必然按成品库重查',
    );
  });

  test('WhosLocalLibrary reset 后真重跑加载', () async {
    var loads = 0;
    final library = WhosLocalLibrary.fromWorks(const []);
    library.loadOverrideForTest = () async {
      loads++;
      return true;
    };
    expect(await library.ensureLoaded(), isTrue);
    expect(await library.ensureLoaded(), isTrue);
    expect(loads, 1, reason: '加载成功后走缓存，不重跑');
    await library.resetForReload();
    expect(library.isLoaded, isFalse);
    expect(await library.ensureLoaded(), isTrue);
    expect(loads, 2, reason: '库换动重置后必须按新库重加载');
  });
}
