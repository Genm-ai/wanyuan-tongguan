// 115 磁力批量：提取（混合文本/分隔/去重/纯哈希/无效跳过）、
// 逐条提交报结果、离线页剪贴板自动填+一键全部离线。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/cloud_drive/cloud_115_offline.dart';
import 'package:fqapp/cloud_drive/cloud_pan115_offline_page.dart';
import 'package:fqapp/cloud_drive/magnet_offline.dart';
import 'package:http/http.dart' as http;

const _h1 = '0123456789ABCDEF0123456789ABCDEF01234567';
const _h2 = 'FEDCBA9876543210FEDCBA9876543210FEDCBA98';

void main() {
  test('提取：混合文本多条、尾随标点剥掉', () {
    final links = extractMagnetLinks(
      '看看这个 magnet:?xt=urn:btih:$_h1&dn=a，还有\n'
      'magnet:?xt=urn:btih:$_h2。',
    );
    expect(links.length, 2);
    expect(links[0], contains(_h1));
    expect(links[1], 'magnet:?xt=urn:btih:$_h2');
  });

  test('提取：同哈希不同 dn 去重', () {
    final links = extractMagnetLinks(
      'magnet:?xt=urn:btih:$_h1&dn=a magnet:?xt=urn:btih:${_h1.toLowerCase()}&dn=b',
    );
    expect(links.length, 1);
  });

  test('提取：纯哈希行转磁力，无效文本跳过', () {
    expect(extractMagnetLinks(_h1), ['magnet:?xt=urn:btih:$_h1']);
    expect(extractMagnetLinks('没有链接的文本'), isEmpty);
    expect(extractMagnetLinks('magnet:?xt=urn:sha1:abc'), isEmpty);
  });

  const ed2k =
      'ed2k://|file|JUR-444.mp4|12120717966|'
      '44dde8eb8a5a9e49137ec2cb1360149b|/';

  test('提取：ED2K 单条/混合文本/同哈希去重/残链跳过', () {
    expect(extractOfflineLinks(ed2k), [ed2k]);
    expect(ed2kHashOf(ed2k), '44dde8eb8a5a9e49137ec2cb1360149b');
    expect(ed2kFileNameOf(ed2k), 'JUR-444.mp4');
    final mixed = extractOfflineLinks(
      '先看 $ed2k，再来 magnet:?xt=urn:btih:$_h1。\n'
      '重复 ed2k://|file|JUR-444.mp4|12120717966|'
      '44DDE8EB8A5A9E49137EC2CB1360149B|/',
    );
    expect(mixed.length, 2);
    expect(mixed[0], ed2k);
    expect(mixed[1], contains(_h1));
    expect(
      extractOfflineLinks('ed2k://|file|x.mp4|123|ABC|/'),
      isEmpty,
      reason: '哈希不满 32 位的残链不提取、不假提交',
    );
    expect(
      extractOfflineLinks(
        'ed2k://|file|A%20B.mp4|99|'
        '0123456789abcdef0123456789abcdef|h=XYZ|/',
      ).single,
      contains('h=XYZ'),
    );
  });

  testWidgets('离线页：剪贴板 ED2K 自动填，一键离线提交', (tester) async {
    final submitted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPan115OfflinePage(
          loadTasks: () async => const [],
          loadQuota: () async => null,
          searchFiles: (_) async => const [],
          readClipboard: () async => ed2k,
          submitMagnet: (url) async {
            submitted.add(url);
            return const Pan115SubmitResult(ok: true);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('pan115-magnet-input')),
    );
    expect(field.controller!.text, ed2k);
    await tester.tap(find.byKey(const ValueKey('pan115-magnet-submit')));
    await tester.pumpAndSettle();
    expect(submitted, [ed2k]);
    expect(find.textContaining('成功 1 / 共 1'), findsOneWidget);
  });

  test('批量提交：逐条报、失败不中断', () async {
    var calls = 0;
    final progress = <int>[];
    final results = await submitMagnetBatch(
      ['magnet:?xt=urn:btih:$_h1', 'magnet:?xt=urn:btih:$_h2'],
      submit: (url) async {
        calls++;
        if (calls == 1) throw Exception('boom');
        return const Pan115SubmitResult(ok: true);
      },
      onProgress: (done, total, item) => progress.add(done),
    );
    expect(results.map((r) => r.ok), [false, true]);
    expect(progress, [1, 2]);
  });

  testWidgets('离线页：剪贴板磁力自动填，一键全部离线逐条报', (tester) async {
    final submitted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPan115OfflinePage(
          loadTasks: () async => const [],
          loadQuota: () async => null,
          searchFiles: (_) async => const [],
          readClipboard: () async =>
              'magnet:?xt=urn:btih:$_h1\nmagnet:?xt=urn:btih:$_h2',
          submitMagnet: (url) async {
            submitted.add(url);
            return const Pan115SubmitResult(ok: true);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('pan115-magnet-input')),
    );
    expect(field.controller!.text, contains(_h1));
    await tester.tap(find.byKey(const ValueKey('pan115-magnet-submit')));
    await tester.pumpAndSettle();
    expect(submitted.length, 2);
    expect(
      find.byKey(const ValueKey('pan115-magnet-result-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('pan115-magnet-result-1')),
      findsOneWidget,
    );
    expect(find.textContaining('成功 2 / 共 2'), findsOneWidget);
  });

  test('115提交失败回包原因与错误码不丢弃', () {
    final r = pan115SubmitResultOf(utf8.encode(jsonEncode({
      'state': false,
      'errno': 10008,
      'error_msg': '离线任务数已达上限',
    })));
    expect(r.ok, isFalse);
    expect(r.errorCode, '10008');
    expect(r.message, contains('已达上限'));
    expect(r.message, contains('10008'));
  });

  test('115任务列表失败原因解析', () {
    final tasks = pan115TasksOf(jsonEncode({
      'tasks': [
        {
          'info_hash': 'ABC',
          'name': 'SONE-351.mp4',
          'status': -1,
          'percentDone': 0,
          'message': '磁力无资源',
        },
      ],
    }));
    expect(tasks.single.failed, isTrue);
    expect(tasks.single.message, '磁力无资源');
  });

  test('115任务列表翻页拉满超过120条', () async {
    // 2026-12-15 晚截图离线中218条：旧上限4页=120条，
    // 超出的永远轮询不到。现翻到短页为止并报完整。
    var pages = 0;
    final client = Pan115OfflineClient(
      client: http.Client(),
      cookie: 'x',
      send: (method, url, {form, userAgent}) async {
        pages++;
        final page = int.parse(url.queryParameters['page'] ?? '1');
        final start = (page - 1) * 30;
        final count = start >= 218 ? 0 : (218 - start > 30 ? 30 : 218 - start);
        return utf8.encode(jsonEncode({
          'tasks': [
            for (var i = 0; i < count; i++)
              {
                'info_hash': 'hash${start + i}',
                'name': 'task${start + i}',
                'status': 1,
                'percentDone': 10,
              },
          ],
        }));
      },
    );
    final listing = await client.listAllTasksComplete();
    expect(listing.tasks.length, 218);
    expect(listing.complete, isTrue);
    expect(pages, 8);
  });

  test('115任务列表站方忽略翻页整页无新行即停', () async {
    var pages = 0;
    final client = Pan115OfflineClient(
      client: http.Client(),
      cookie: 'x',
      send: (method, url, {form, userAgent}) async {
        pages++;
        return utf8.encode(jsonEncode({
          'tasks': [
            for (var i = 0; i < 30; i++)
              {'info_hash': 'h$i', 'name': 't$i', 'status': 1},
          ],
        }));
      },
    );
    final listing = await client.listAllTasksComplete();
    expect(listing.tasks.length, 30);
    expect(listing.complete, isTrue);
    expect(pages, 2);
  });
}
