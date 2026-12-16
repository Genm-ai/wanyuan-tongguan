// 内置站点热更新单测（2026-12-16 用户令「内置站点也要支
// 持热更新来更新」）：选版口径（只进不退/整包区间/随包同
// 版不重复下）、下载验签安装当场生效、坏包整套拒装旧站不
// 动、落盘残套读取侧整套不认回落随包。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_site_update.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:fqapp/services/site_library_hot_files.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String _sqlText(String code) {
  final codeSha = sha256.convert(utf8.encode(code)).toString();
  final payload = computeSiteLibraryPayloadSha256(
    stations: [(siteId: 'demo', kind: 'pyImport', name: '演示站')],
    codes: [(siteId: 'demo', codeSha256: codeSha)],
    assets: const [],
    manifest: (
      formatVersion: '1',
      coreVersion: '2026.11.27',
      libraryVersion: '20261216',
    ),
  );
  final signature = computeSiteLibrarySignature(payload);
  return '''
INSERT INTO "schema_meta" VALUES('format','site_library');
INSERT INTO "schema_meta" VALUES('station_count','1');
INSERT INTO "manifest" VALUES(1,'20261216',1,'$payload','$signature','1','2026.11.27');
INSERT INTO "stations" VALUES('demo','demo','演示站','pyImport','video','video',0,1,NULL,NULL,1);
INSERT INTO "station_code" VALUES('demo','demo.py','$code','$codeSha',NULL,NULL,NULL,${code.length});
''';
}

List<int> _sqlGz(String code) => gzip.encode(utf8.encode(_sqlText(code)));

List<int> _rosterBytes() => utf8.encode(
  jsonEncode({
    'library_version': '20261216',
    'stations': [
      {
        'id': 'demo',
        'siteId': 'demo',
        'name': '演示站',
        'zone': 'video',
        'adult': false,
        'sort': 1,
        'kind': 'pyImport',
      },
    ],
  }),
);

Map<String, Object?> _fileJson(List<int> bytes, String url) => {
  'url': url,
  'sha256': sha256.convert(bytes).toString(),
  'size': bytes.length,
};

BuiltinSiteUpdateEntry _entry({
  int version = 2,
  int minShell = 0,
  int maxShell = 0,
  String sqlSha = '',
}) {
  BuiltinSiteUpdateFile file(String sha) => BuiltinSiteUpdateFile(
    urls: const ['https://example.invalid/x'],
    sha256: sha.isEmpty ? 'a' * 64 : sha,
    size: 10,
  );
  return BuiltinSiteUpdateEntry(
    version: version,
    stationCount: 614,
    sql: file(sqlSha),
    roster: file(''),
    minShellVersionCode: minShell,
    maxShellVersionCode: maxShell,
  );
}

void main() {
  group('选版口径', () {
    test('只装比已装大的，取最大版', () {
      final picked = selectBuiltinSiteUpdate(
        [_entry(version: 1), _entry(version: 3), _entry(version: 2)],
        installedVersion: 1,
        shellVersionCode: 202612138,
      );
      expect(picked?.version, 3);
      expect(
        selectBuiltinSiteUpdate(
          [_entry(version: 1)],
          installedVersion: 1,
          shellVersionCode: 202612138,
        ),
        isNull,
      );
    });

    test('整包区间外不装（旧热库不倒退覆盖新随包）', () {
      expect(
        selectBuiltinSiteUpdate(
          [_entry(maxShell: 202612138)],
          installedVersion: 0,
          shellVersionCode: 202612139,
        ),
        isNull,
      );
      expect(
        selectBuiltinSiteUpdate(
          [_entry(minShell: 202612139)],
          installedVersion: 0,
          shellVersionCode: 202612138,
        ),
        isNull,
      );
      expect(
        selectBuiltinSiteUpdate(
          [_entry(minShell: 202612130, maxShell: 202612138)],
          installedVersion: 0,
          shellVersionCode: 202612138,
        )?.version,
        2,
      );
    });

    test('随包资产已是同一份 sql 不重复下载', () {
      final sha = 'b' * 64;
      expect(
        selectBuiltinSiteUpdate(
          [_entry(sqlSha: sha)],
          installedVersion: 0,
          shellVersionCode: 202612138,
          bundledSqlSha256: sha,
        ),
        isNull,
      );
    });
  });

  group('下载安装', () {
    late Directory support;
    late List<int> sqlBytes;
    late List<int> rosterBytes;
    var applied = 0;

    BuiltinSiteUpdateService service({
      required http.Client client,
      String? bundledSha,
    }) {
      return BuiltinSiteUpdateService(
        client: client,
        supportDirectoryProvider: () async => support,
        shellVersionCodeProvider: () async => 202612138,
        bundledSqlShaProvider: () async => bundledSha,
        applyInstalled: () async => applied++,
      );
    }

    http.Client clientFor({
      List<int>? sql,
      List<int>? roster,
      int version = 202612161030,
      int stationCount = 1,
    }) {
      final manifest = jsonEncode({
        'version': 1,
        'updates': [
          {
            'version': version,
            'stationCount': stationCount,
            'notes': '测试热更新',
            'maxShellVersionCode': 202612138,
            'sql': _fileJson(sql ?? sqlBytes, 'https://x.invalid/lib.gz'),
            'roster': _fileJson(
              roster ?? rosterBytes,
              'https://x.invalid/roster.json',
            ),
          },
        ],
      });
      return MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('manifest.json')) {
          return http.Response.bytes(utf8.encode(manifest), 200);
        }
        if (url.endsWith('lib.gz')) {
          return http.Response.bytes(sql ?? sqlBytes, 200);
        }
        if (url.endsWith('roster.json')) {
          return http.Response.bytes(roster ?? rosterBytes, 200);
        }
        return http.Response('not found', 404);
      });
    }

    setUp(() async {
      support = await Directory.systemTemp.createTemp('builtin_site_test_');
      sqlBytes = _sqlGz('print(1)');
      rosterBytes = _rosterBytes();
      applied = 0;
    });

    tearDown(() async {
      if (await support.exists()) await support.delete(recursive: true);
    });

    test('验签通过整套安装并当场生效，重复查不重装', () async {
      final svc = service(client: clientFor());
      final state = await svc.checkManually();
      expect(state.phase, BuiltinSiteUpdatePhase.updated);
      expect(state.installedVersion, 202612161030);
      expect(state.stationCount, 1);
      expect(applied, 1);
      final installed = await readVerifiedBuiltinSiteHotFiles(support);
      expect(installed, isNotNull);
      expect(installed!.meta.version, 202612161030);
      expect(installed.sqlBytes, sqlBytes);
      expect(
        await readVerifiedBuiltinSiteHotRoster(support),
        utf8.decode(rosterBytes),
      );

      final again = await svc.checkManually();
      expect(again.phase, BuiltinSiteUpdatePhase.upToDate);
      expect(applied, 1);
    });

    test('签名坏的库整套拒装，旧站不动不生效', () async {
      // code_text 被改但清单哈希按改后文件算：传输校验能过，
      // 站点库签名/代码哈希校验必须挡下。
      final tampered = gzip.encode(
        utf8.encode(_sqlText('print(1)').replaceAll('print(1)', 'print(2)')),
      );
      final svc = service(client: clientFor(sql: tampered));
      final state = await svc.checkManually();
      expect(state.phase, BuiltinSiteUpdatePhase.failed);
      expect(applied, 0);
      expect(await readBuiltinSiteHotMeta(support), isNull);
      expect(await readVerifiedBuiltinSiteHotFiles(support), isNull);
    });

    test('名单与库对不上整套拒装', () async {
      final badRoster = utf8.encode(
        jsonEncode({
          'stations': [
            {
              'id': 'other',
              'siteId': 'other',
              'name': '别的站',
              'kind': 'pyImport',
            },
          ],
        }),
      );
      final svc = service(client: clientFor(roster: badRoster));
      final state = await svc.checkManually();
      expect(state.phase, BuiltinSiteUpdatePhase.failed);
      expect(applied, 0);
      expect(await readBuiltinSiteHotMeta(support), isNull);
    });

    test('清单全 404 静默已是最新（还没上架不是故障）', () async {
      final svc = service(
        client: MockClient((_) async => http.Response('nf', 404)),
      );
      final state = await svc.checkManually();
      expect(state.phase, BuiltinSiteUpdatePhase.upToDate);
      expect(applied, 0);
    });

    test('落盘残套（meta 与文件对不上）整套不认', () async {
      await installBuiltinSiteHotFiles(
        support,
        sqlBytes: sqlBytes,
        rosterBytes: rosterBytes,
        meta: BuiltinSiteHotMeta(
          version: 5,
          sqlSha256: sha256.convert(sqlBytes).toString(),
          rosterSha256: sha256.convert(rosterBytes).toString(),
          stationCount: 1,
        ),
      );
      expect(await readVerifiedBuiltinSiteHotFiles(support), isNotNull);
      // 模拟落盘中途被杀：sql 已换新、meta 还是旧的。
      final dir = builtinSiteHotDir(support);
      await File(
        '${dir.path}/$builtinSiteHotSqlName',
      ).writeAsBytes(_sqlGz('print(9)'));
      expect(await readVerifiedBuiltinSiteHotFiles(support), isNull);
    });
  });
}
