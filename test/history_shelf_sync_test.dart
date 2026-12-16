import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/history_shelf_sync.dart';
import 'package:fqapp/services/shelf_store.dart';

MediaItem item(String id, String kind, {String title = '作品'}) => MediaItem(
  id: id,
  title: title,
  cover: '',
  author: '',
  badge: '',
  ep: '',
  kind: kind,
);

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('shelf_hist');
    Hive.init(dir.path);
    await ShelfStore.instance.init();
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('历史条目映射分区 kind 全覆盖', () {
    for (final kind in ['book', 'video', 'manju', 'manga', 'audio', 'film']) {
      final m = HistoryShelfSync.itemFromHistory({
        'id': 'x1',
        'kind': kind,
        'title': '标题',
        'time': 1000,
      });
      expect(m, isNotNull);
      expect(m!.kind, kind);
    }
    expect(HistoryShelfSync.itemFromHistory({'id': '', 'title': 't'}), isNull);
    expect(HistoryShelfSync.itemFromHistory({'id': 'a', 'title': ''}), isNull);
  });

  test('听书历史作用域 id 入架用真实 bookId（飞卢听书实报）', () async {
    // 历史落盘 id 是作用域键 audio:engine:…，contentId 才是 bookId。
    final m = HistoryShelfSync.itemFromHistory({
      'id': 'audio:engine:jar:zakatv:go_tingshu:https://ts.faloo.com/listen/2',
      'contentId': 'engine:jar:zakatv:go_tingshu:https://ts.faloo.com/listen/2',
      'kind': 'audio',
      'title': '1949，我率桂军南征东南亚',
      'time': 1000,
    })!;
    expect(m.id, 'engine:jar:zakatv:go_tingshu:https://ts.faloo.com/listen/2');
    // 老历史没 contentId 时剥作用域前缀兜底。
    final legacy = HistoryShelfSync.itemFromHistory({
      'id': 'manga:engine:site-a:book1',
      'kind': 'manga',
      'title': '漫画',
      'time': 1000,
    })!;
    expect(legacy.id, 'engine:site-a:book1');
  });

  test('书架老坏记录读时归一、与新记录不双卡、能删掉', () async {
    final store = ShelfStore.instance;
    // 老坏自动记录：id 带 audio: 前缀、按作用域键落盘。
    final bad = MediaItem(
      id: 'audio:engine:jar:zakatv:go_tingshu:book9',
      title: '飞卢听书某书',
      cover: '',
      author: '',
      badge: '',
      ep: '',
      kind: 'audio',
      source: 'fanqie',
    );
    await store.upsertAutoHistory([(bad, 1000)]);
    var records = store.records();
    expect(records, hasLength(1));
    expect(records.single.item.id, 'engine:jar:zakatv:go_tingshu:book9');
    // 归一后的新历史同步进来：只留一张卡。
    final good = HistoryShelfSync.itemFromHistory({
      'id': 'audio:engine:jar:zakatv:go_tingshu:book9',
      'contentId': 'engine:jar:zakatv:go_tingshu:book9',
      'kind': 'audio',
      'title': '飞卢听书某书',
      'time': 2000,
    })!;
    await store.upsertAutoHistory([(good, 2000)]);
    records = store.records();
    expect(records, hasLength(1));
    expect(records.single.item.id, 'engine:jar:zakatv:go_tingshu:book9');
    // 按归一键删除，老键一并清掉不复活。
    await store.removeKeys([ShelfStore.keyOf(records.single.item)]);
    expect(store.records(), isEmpty);
  });

  test('自动入架去重更新时间，手动收藏不降级', () async {
    final store = ShelfStore.instance;
    expect(await store.upsertAutoHistory([(item('1', 'video'), 1000)]), 1);
    expect(await store.upsertAutoHistory([(item('1', 'video'), 1000)]), 0);
    expect(await store.upsertAutoHistory([(item('1', 'video'), 2000)]), 1);
    var rec = store.records().single;
    expect(rec.auto, isTrue);
    expect(rec.addedAt.millisecondsSinceEpoch, 2000);

    await store.add(item('2', 'book'));
    expect(await store.upsertAutoHistory([(item('2', 'book'), 9999)]), 0);
    rec = store.records().firstWhere((r) => r.item.id == '2');
    expect(rec.auto, isFalse);
  });

  test('历史 source/badge 随自动入架落盘，异 kind 旧自动记录归位清掉', () async {
    final store = ShelfStore.instance;
    // 旧自动记录：影视作品当年记 kind=video、无 source，躺在短剧区。
    await store.upsertAutoHistory([(item('MUKD-599', 'video'), 1000)]);
    expect(store.records().single.item.kind, 'video');
    // 新历史带真实 kind + source：同一部只留 film 一份。
    final fromHistory = HistoryShelfSync.itemFromHistory({
      'id': 'MUKD-599',
      'kind': 'film',
      'title': '某片',
      'source': 'engine:filmsite',
      'time': 1000,
    })!;
    await store.upsertAutoHistory([(fromHistory, 1000)]);
    final records = store.records();
    expect(records, hasLength(1));
    expect(records.single.item.kind, 'film');
    expect(records.single.item.source, 'engine:filmsite');
  });

  test('删除自动条目墓碑防复活，再看更新时间重新入架', () async {
    final store = ShelfStore.instance;
    await store.upsertAutoHistory([(item('1', 'manga'), 1000)]);
    await store.removeKeys([ShelfStore.keyOf(item('1', 'manga'))]);
    expect(store.records(), isEmpty);
    expect(await store.upsertAutoHistory([(item('1', 'manga'), 1000)]), 0);
    expect(store.records(), isEmpty);
    expect(await store.upsertAutoHistory([(item('1', 'manga'), 3000)]), 1);
    expect(store.records().single.item.id, '1');
  });

  test('演员库历史自动入架身份归一+保存链接（书架被盾拦定根）', () async {
    // 新历史：source 带演员库身份，保存本地数据库播放链接。
    final m = HistoryShelfSync.itemFromHistory({
      'id': 'actress:work:juy-854',
      'kind': 'film',
      'title': 'JUY-854 某片',
      'source': 'actress:local:juy-854',
      'badge': '演员库',
      'playRouteOrigin': 'local',
      'playRouteId': 'local-0',
      'playRouteLabel': '本地库',
      'playRouteUrl': 'https://cdn.example.com/juy854/index.m3u8',
      'playRouteHeaders': {'Referer': 'https://example.com/'},
      'time': 1000,
    })!;
    expect(m.id, 'local:juy-854');
    expect(m.seriesId, 'local:juy-854');
    expect(m.source, 'actress:local:juy-854');
    expect(m.kind, 'film');
    expect(m.playRouteUrl, 'https://cdn.example.com/juy854/index.m3u8');
    expect(m.playRouteHeaders, {'Referer': 'https://example.com/'});
    // 老历史无来源：id 是历史键 actress:work:…，归一 local:…。
    final legacy = HistoryShelfSync.itemFromHistory({
      'id': 'actress:work:AARM-002',
      'kind': 'film',
      'title': 'AARM-002 某片',
      'time': 1000,
    })!;
    expect(legacy.id, 'local:AARM-002');
    expect(legacy.source, 'actress:local:AARM-002');
    // 存量坏自动记录读时归一、与新记录不双卡、链接保留、能删。
    final store = ShelfStore.instance;
    final bad = MediaItem(
      id: 'actress:work:juy-854',
      title: 'JUY-854 某片',
      cover: '',
      author: '',
      badge: '',
      ep: '',
      kind: 'film',
      source: 'fanqie',
      seriesId: 'actress:work:juy-854',
    );
    await store.upsertAutoHistory([(bad, 1000)]);
    var records = store.records();
    expect(records, hasLength(1));
    expect(records.single.item.id, 'local:juy-854');
    await store.upsertAutoHistory([(m, 2000)]);
    records = store.records();
    expect(records, hasLength(1));
    expect(
      records.single.item.playRouteUrl,
      'https://cdn.example.com/juy854/index.m3u8',
    );
    await store.removeKeys([ShelfStore.keyOf(records.single.item)]);
    expect(store.records(), isEmpty);
  });
}
