import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/site_recycle_bin.dart';
import 'package:fqapp/services/source_detect.dart';
import 'package:fqapp/services/source_purge.dart';
import 'package:fqapp/services/source_registry.dart';

DetectOutcome outcome(DetectState state, String detail) => DetectOutcome(
  siteId: 'x',
  name: '站',
  kindLabel: 'py',
  state: state,
  passed: state == DetectState.dead ? 0 : 2,
  total: 4,
  detail: detail,
  ms: 1,
  steps: const [],
);

SourceEntry entry(String id, {Map<String, dynamic> extra = const {}}) =>
    SourceEntry(id: id, name: id, kind: SourceKind.pyImport, extra: extra);

void main() {
  group('purgeVerdictOf', () {
    test('三轮全失效判死', () {
      expect(
        purgeVerdictOf([
          outcome(DetectState.dead, '分类没出数据'),
          outcome(DetectState.dead, '列表空'),
          outcome(DetectState.dead, '详情没有选集'),
        ]),
        PurgeVerdict.dead,
      );
    });

    test('任一轮部分可用即活', () {
      expect(
        purgeVerdictOf([
          outcome(DetectState.dead, 'x'),
          outcome(DetectState.part, '分类 3'),
        ]),
        PurgeVerdict.alive,
      );
    });

    test('盾挡不判死', () {
      expect(
        purgeVerdictOf([
          outcome(DetectState.dead, 'HTTP 403 cloudflare'),
          outcome(DetectState.dead, 'HTTP 403'),
          outcome(DetectState.dead, 'Just a moment'),
        ]),
        PurgeVerdict.unknown,
      );
    });

    test('无法判定不判死', () {
      expect(
        purgeVerdictOf([
          outcome(DetectState.none, '检测超时'),
          outcome(DetectState.dead, 'x'),
          outcome(DetectState.dead, 'x'),
        ]),
        PurgeVerdict.unknown,
      );
    });
  });

  group('SourcePurgeService.run', () {
    test('导入站与内置站判死同口径自动卸载', () async {
      final deleted = <String>[];
      final report = await SourcePurgeService.run(
        [
          entry('imported'),
          entry(
            'builtin',
            extra: {'sqlManaged': true, 'siteZone': 'builtin', 'bundled': true},
          ),
          entry('alive'),
        ],
        detectOne: (e) async => e.id == 'alive'
            ? outcome(DetectState.ok, '可用')
            : outcome(DetectState.dead, '分类与搜索都没出数据'),
        deleteBatch: (ids) async {
          deleted.addAll(ids);
          return ids.length;
        },
      );
      expect(deleted, containsAll(['imported', 'builtin']));
      expect(report.deleted.length, 2);
      expect(report.summaryText, contains('已移入回收站：builtin'));
    });

    test('断网整批不删', () async {
      final deleted = <String>[];
      final report = await SourcePurgeService.run(
        [for (var i = 0; i < 6; i++) entry('s$i')],
        detectOne: (e) async =>
            outcome(DetectState.dead, 'SocketException: Connection failed'),
        deleteBatch: (ids) async {
          deleted.addAll(ids);
          return ids.length;
        },
      );
      expect(report.networkAbort, isTrue);
      expect(deleted, isEmpty);
    });

    test('中途取消已删如实列', () async {
      var calls = 0;
      final report = await SourcePurgeService.run(
        [entry('a'), entry('b')],
        isCancelled: () => calls > 3,
        detectOne: (e) async {
          calls++;
          return outcome(DetectState.dead, '分类没出数据');
        },
        deleteBatch: (ids) async => ids.length,
      );
      expect(report.sites, isNotEmpty);
    });
  });

  group('uninstallDeadOutcomes（一键检测报告卸载失效站）', () {
    DetectOutcome outcomeOf(String id, DetectState state, String detail) =>
        DetectOutcome(
          siteId: id,
          name: id,
          kindLabel: 'py',
          state: state,
          passed: state == DetectState.dead ? 0 : 2,
          total: 4,
          detail: detail,
          ms: 1,
          steps: const [],
        );

    test('失效站进回收站、盾挡与可用站不删、zone 按形态归', () async {
      final binned = <SiteRecycleEntry>[];
      final result = await uninstallDeadOutcomes(
        [
          outcomeOf('imported', DetectState.dead, '分类没出数据'),
          outcomeOf('builtin', DetectState.dead, '列表空'),
          outcomeOf('hope', DetectState.dead, '详情没有选集'),
          outcomeOf('shielded', DetectState.dead, 'HTTP 403 cloudflare'),
          outcomeOf('alive', DetectState.ok, '可用'),
        ],
        lookup: (id) => switch (id) {
          'builtin' => entry(
            id,
            extra: {'sqlManaged': true, 'siteZone': 'builtin', 'bundled': true},
          ),
          'hope' => SourceEntry(id: id, name: id, kind: SourceKind.hopePlugin),
          _ => entry(id),
        },
        addToBin: (entries) async => binned.addAll(entries),
        detectOne: (e) async => outcomeOf(e.id, DetectState.dead, '分类没出数据'),
      );
      expect(result.removed, 3);
      expect(result.shieldedSkipped, 1);
      expect(result.networkAbort, isFalse);
      expect(
        {for (final e in binned) e.id: e.zone},
        {'imported': 'import', 'builtin': 'builtin', 'hope': 'plugin'},
      );
      expect(binned.every((e) => e.origin == '源检测自动删除'), isTrue);
    });

    test('多数连接失败按断网整批不删', () async {
      final binned = <SiteRecycleEntry>[];
      final result = await uninstallDeadOutcomes(
        [
          for (var i = 0; i < 6; i++)
            outcomeOf('s$i', DetectState.dead, 'SocketException: timeout'),
        ],
        lookup: entry,
        addToBin: (entries) async => binned.addAll(entries),
      );
      expect(result.networkAbort, isTrue);
      expect(result.removed, 0);
      expect(binned, isEmpty);
    });

    test('单轮快检失效但复核活着不卸载', () async {
      final binned = <SiteRecycleEntry>[];
      var rounds = 0;
      final result = await uninstallDeadOutcomes(
        [outcomeOf('flaky', DetectState.dead, '分类没出数据')],
        lookup: entry,
        addToBin: (entries) async => binned.addAll(entries),
        detectOne: (e) async {
          rounds++;
          return outcomeOf(
            e.id,
            rounds < 3 ? DetectState.dead : DetectState.ok,
            '复核',
          );
        },
      );
      expect(result.removed, 0);
      expect(binned, isEmpty);
    });

    test('壳侧失败（客户端建不出来）不判死不卸载', () async {
      final binned = <SiteRecycleEntry>[];
      final result = await uninstallDeadOutcomes(
        [
          outcomeOf('a', DetectState.dead, '站源当前不可用（客户端建不出来）'),
          outcomeOf('b', DetectState.dead, 'py 文件不存在'),
        ],
        lookup: entry,
        addToBin: (entries) async => binned.addAll(entries),
        detectOne: (e) async => outcomeOf(e.id, DetectState.dead, 'x'),
      );
      expect(result.removed, 0);
      expect(binned, isEmpty);
      expect(
        purgeVerdictOf([
          outcomeOf('a', DetectState.dead, 'jar MD5 校验不符'),
          outcomeOf('a', DetectState.dead, 'jar MD5 校验不符'),
          outcomeOf('a', DetectState.dead, 'jar MD5 校验不符'),
        ]),
        PurgeVerdict.unknown,
      );
    });

    test('插件区 sqlManaged 行 zone 归 plugin 不连累内置', () {
      expect(
        purgeRecycleZoneOf(
          entry(
            'plugin:seed_x',
            extra: {'sqlManaged': true, 'siteZone': 'plugin'},
          ),
        ),
        'plugin',
      );
      expect(
        purgeRecycleZoneOf(
          entry(
            'seed_x',
            extra: {'sqlManaged': true, 'siteZone': 'builtin', 'bundled': true},
          ),
        ),
        'builtin',
      );
    });
  });
}
