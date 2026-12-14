import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/mp_auto_offline.dart';

void main() {
  MpAutoOfflineEngine engine({
    List<MpSubscription> subs = const [],
    List<MpAutoTask> tasks = const [],
    int total = 0,
    List<String> providers = const ['pan115'],
    List<MpCandidate> cands = const [],
    bool submitOk = true,
    String poll = 'done',
    Future<List<MpCandidate>> Function(MpSubscription)? candidatesFn,
    Future<bool> Function(String, String, String)? submitFn,
    void Function(List<MpAutoTask>)? onSave,
    void Function(MpAutoTask)? onIngest,
  }) {
    return MpAutoOfflineEngine(
      loadState: () async =>
          (subs: subs, tasks: tasks, submittedTotal: total),
      saveState: (s, t, total2) async => onSave?.call(t),
      loggedProviders: () async => providers,
      candidatesFor: candidatesFn ?? (_) async => cands,
      submit: submitFn ?? (_, _, _) async => submitOk,
      pollDone: (_) async => poll,
      cleanAds: (_) async => 2,
      ingest: (t) async => onIngest?.call(t),
    );
  }

  const sub = MpSubscription(
    kind: MpSubKind.actress, key: 'actress:1', name: '女优甲', personId: 1,
  );
  const cand = (
    code: 'SONE-351', title: '作品甲', actress: '女优甲', cover: '',
    links: ['magnet:?xt=urn:btih:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'],
  );

  test('订阅查新自动提交离线', () async {
    List<MpAutoTask> saved = [];
    final r = await engine(
      subs: [sub], cands: [cand], onSave: (t) => saved = t,
    ).runOnce();
    expect(r.newTasks, 1);
    expect(r.submitted, 1);
    expect(saved.single.status, MpTaskStatus.offlining);
    expect(saved.single.provider, 'pan115');
  });

  const codeSub = MpSubscription(
    kind: MpSubKind.code, key: 'code:SONE351', name: '作品甲',
    code: 'SONE-351', movieId: 'db1', cover: 'c.jpg',
  );

  test('番号订阅磁力还没出先建等待任务出现自动补链离线', () async {
    List<MpAutoTask> saved = [];
    var r = await engine(
      subs: [codeSub],
      cands: const [(code: 'SONE-351', title: '作品甲', actress: '',
          cover: 'c.jpg', links: <String>[])],
      onSave: (t) => saved = t,
    ).runOnce();
    expect(r.newTasks, 1);
    expect(r.submitted, 0);
    expect(saved.single.status, MpTaskStatus.waiting);
    expect(saved.single.link, isEmpty);
    expect(saved.single.message, contains('等磁力'));
    expect(r.message, contains('等磁力 1'));
    // 下一轮磁力站出磁力：等待任务补链并提交，不重复建任务。
    r = await engine(
      subs: [codeSub], tasks: saved, cands: [cand],
      onSave: (t) => saved = t,
    ).runOnce();
    expect(r.newTasks, 0);
    expect(r.submitted, 1);
    expect(saved.single.status, MpTaskStatus.offlining);
    expect(saved.single.link, contains('magnet:'));
  });

  test('没登录网盘也先获取磁力建等待任务', () async {
    List<MpAutoTask> saved = [];
    final r = await engine(
      providers: const [], subs: [codeSub], cands: [cand],
      onSave: (t) => saved = t,
    ).runOnce();
    expect(r.newTasks, 1);
    expect(r.submitted, 0);
    expect(saved.single.status, MpTaskStatus.waiting);
    expect(saved.single.link, contains('magnet:'));
    expect(saved.single.message, contains('未登录网盘'));
  });

  test('订阅账本存磁力站作品id封面往返', () {
    final back = MpSubscription.fromJson(codeSub.toJson());
    expect(back.movieId, 'db1');
    expect(back.cover, 'c.jpg');
  });

  test('按番号去重已离线跳过', () async {
    final r = await engine(
      subs: [sub], cands: [cand],
      tasks: const [
        MpAutoTask(id: 'x', code: 'SONE-351', title: '旧',
            status: MpTaskStatus.ingested),
      ],
    ).runOnce();
    expect(r.newTasks, 0);
  });

  test('没登录网盘不跑明示', () async {
    List<MpAutoTask> saved = [];
    final r = await engine(
      providers: const [],
      tasks: const [MpAutoTask(id: 'x', code: 'A-1', title: 't', link: 'magnet:?xt=urn:btih:BBBB')],
      onSave: (t) => saved = t,
    ).runOnce();
    expect(r.submitted, 0);
    expect(r.message, contains('未登录网盘'));
    expect(saved.single.status, MpTaskStatus.waiting);
  });

  test('额度上限1500暂停提交', () async {
    final r = await engine(
      total: 1500, cands: [cand], subs: [sub],
    ).runOnce();
    expect(r.submitted, 0);
  });

  test('离线完成清广告刮削入库通知', () async {
    MpAutoTask? ingested;
    List<MpAutoTask> saved = [];
    final r = await engine(
      tasks: const [
        MpAutoTask(id: 'x', code: 'SONE-351', title: 't',
            status: MpTaskStatus.offlining, provider: 'pan115'),
      ],
      onSave: (t) => saved = t,
      onIngest: (t) => ingested = t,
    ).runOnce();
    expect(r.ingested, 1);
    expect(saved.single.status, MpTaskStatus.ingested);
    expect(saved.single.adCleaned, 2);
    expect(ingested?.code, 'SONE-351');
  });

  test('离线失败自动重试后落失败', () async {
    List<MpAutoTask> saved = [];
    await engine(
      poll: 'failed',
      tasks: const [
        MpAutoTask(id: 'x', code: 'A-1', title: 't', retries: 3,
            status: MpTaskStatus.offlining),
      ],
      onSave: (t) => saved = t,
    ).runOnce();
    expect(saved.single.status, MpTaskStatus.failed);
  });

  test('已有磁力等待任务先提交不被慢查新堵住且增量落盘', () async {
    var saves = 0;
    List<MpAutoTask> saved = [];
    final r = await engine(
      subs: [codeSub],
      tasks: const [
        MpAutoTask(id: 'w', code: 'HEZ-945', title: '等待作',
            link: 'magnet:?xt=urn:btih:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'),
      ],
      // 查新极慢（模拟多源等满超时）：旧链提交排查新后，
      // 一轮跑不完提交永远 0（129 实报等待7提交0）。
      candidatesFn: (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return [cand];
      },
      onSave: (t) { saves++; saved = t; },
    ).runOnce();
    expect(r.submitted, 2);
    expect(saved.every((t) => t.status != MpTaskStatus.waiting), isTrue);
    // 增量落盘：不是只在轮末存一次。
    expect(saves, greaterThan(2));
  });

  test('115提交失败自动换PikPak', () async {
    List<MpAutoTask> saved = [];
    final tried = <String>[];
    final r = await engine(
      providers: const ['pan115', 'pikpak'],
      tasks: const [
        MpAutoTask(id: 'w', code: 'HEZ-945', title: '等待作',
            link: 'magnet:?xt=urn:btih:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'),
      ],
      submitFn: (provider, _, _) async {
        tried.add(provider);
        return provider == 'pikpak';
      },
      onSave: (t) => saved = t,
    ).runOnce();
    expect(tried, ['pan115', 'pikpak']);
    expect(r.submitted, 1);
    expect(saved.single.provider, 'pikpak');
    // 提交后同轮轮询（假件 poll=done）即入库，不再等待。
    expect(saved.single.status, MpTaskStatus.ingested);
  });

  test('多订阅并行查新不串行等满', () async {
    final subs = [
      for (var i = 0; i < 8; i++)
        MpSubscription(kind: MpSubKind.code, key: 'code:A$i',
            name: '作$i', code: 'AAA-00$i'),
    ];
    final sw = Stopwatch()..start();
    final r = await engine(
      subs: subs,
      candidatesFn: (sub) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return [(code: sub.code, title: sub.name, actress: '',
            cover: '', links: [
              'magnet:?xt=urn:btih:${'A' * 39}'
              '${sub.code.codeUnitAt(6)}',
            ])];
      },
    ).runOnce();
    sw.stop();
    expect(r.submitted, 8);
    // 串行要 1.6 秒，4 路并行约 0.4 秒。
    expect(sw.elapsedMilliseconds, lessThan(1200));
  });

  test('广告垃圾判定只清广告不动正片', () {
    CloudDriveFile f(String name, int size, [int? dur]) => CloudDriveFile(
          id: name, name: name, isFolder: false,
          kind: CloudFileKind.video, sizeBytes: size, durationSeconds: dur,
        );
    expect(mpIsAdGarbage(f('xuu62.com.mp4', 900 * 1024 * 1024)), isTrue);
    expect(mpIsAdGarbage(f('广告.txt', 100)), isTrue);
    expect(mpIsAdGarbage(f('game.apk', 100)), isTrue);
    expect(mpIsAdGarbage(f('page.html', 100)), isTrue);
    expect(mpIsAdGarbage(f('SONE-351.mp4', 50 * 1024 * 1024)), isTrue);
    expect(
        mpIsAdGarbage(f('SONE-351.mp4', 900 * 1024 * 1024, 20)), isTrue);
    expect(
        mpIsAdGarbage(f('SONE-351.mp4', 900 * 1024 * 1024, 3600)), isFalse);
    expect(
        mpIsAdGarbage(f('madoubt.com KAM-279.mp4', 900 * 1024 * 1024, 3600)),
        isFalse);
  });

  test('迅雷链接解码', () {
    // thunder:// + base64(AA + url + ZZ)
    expect(
      mpDecodeThunder('thunder://QUFodHRwczovL2V4YW1wbGUuY29tL2EubXA0Wlo='),
      'https://example.com/a.mp4',
    );
  });
}
