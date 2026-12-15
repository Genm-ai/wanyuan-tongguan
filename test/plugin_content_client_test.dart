import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/plugin_content_client.dart';
import 'package:fqapp/services/plugin_manager.dart';

InstalledPlugin _plugin(List<String> capabilities) => InstalledPlugin(
  id: 'org.demo.books',
  name: '示例书源',
  version: '1.0.0',
  author: 'Demo',
  description: '',
  zipPath: '/tmp/plugin.zip',
  capabilities: capabilities,
  httpHosts: const ['api.example.com'],
  signedRequestHosts: const [],
  trustLevel: 'unsigned_third_party',
  enabled: true,
);

void main() {
  group('WASM 插件融合接入小说链（12.93）', () {
    test('discover/search/detail/chapters/content 全链命名空间防串', () async {
      final calls = <String>[];
      Future<Map<String, dynamic>> fakeInvoke(
        String op,
        Map<String, dynamic> request,
      ) async {
        calls.add(op);
        switch (op) {
          case 'meta':
            return {
              'discoverChannels': [
                {'id': 'featured', 'name': '精选'},
                {'id': 'rank', 'name': '榜单'},
              ],
            };
          case 'discover':
            return {
              'items': [
                {
                  'bookId': 'b1',
                  'title': '插件书一',
                  'author': '作者甲',
                  'coverUrl': 'https://img.example.com/1.jpg',
                  'category': '玄幻',
                  'latestChapter': '第10章',
                },
              ],
              'nextCursor': 'c2',
              'hasMore': true,
            };
          case 'search':
            expect(request['query'], '插件书');
            return {
              'items': [
                {'bookId': 'b1', 'title': '插件书一'},
              ],
              'hasMore': false,
            };
          case 'detail':
            expect(request['bookId'], 'b1');
            return {
              'bookId': 'b1',
              'title': '插件书一',
              'author': '作者甲',
              'coverUrl': 'https://img.example.com/1.jpg',
              'intro': '简介',
              'category': '玄幻',
              'tags': ['热血'],
              'latestChapter': '第2章',
            };
          case 'chapters':
            if (request['cursor'] == null) {
              return {
                'chapters': [
                  {'chapterId': 'ch1', 'title': '第一章'},
                ],
                'nextCursor': 'p2',
                'hasMore': true,
              };
            }
            return {
              'chapters': [
                {'chapterId': 'ch2', 'title': '第二章'},
              ],
              'hasMore': false,
            };
          case 'content':
            expect(request['bookId'], 'b1');
            expect(request['chapterId'], 'ch1');
            return {
              'title': '第一章',
              'blocks': [
                {'type': 'heading', 'text': '第一章 启程'},
                {'type': 'paragraph', 'text': '正文段落。'},
                {'type': 'divider'},
                {'type': 'paragraph', 'text': '第二段。'},
              ],
            };
          default:
            throw StateError('unexpected op $op');
        }
      }

      final client = PluginContentClient(
        _plugin(['discover', 'search', 'detail', 'chapters', 'content']),
        invokeOverride: fakeInvoke,
      );

      final categories = await client.categories();
      expect(categories.map((c) => c.name), ['精选', '榜单']);

      final page1 = await client.catalog('featured', 1);
      expect(page1.items.single.id, 'wasm:org.demo.books:b1');
      expect(page1.items.single.cover, 'https://img.example.com/1.jpg');
      expect(page1.hasMore, isTrue);

      final found = await client.search('插件书');
      expect(found.single.id, 'wasm:org.demo.books:b1');

      final detail = await client.detail('wasm:org.demo.books:b1');
      expect(detail.id, 'wasm:org.demo.books:b1');
      expect(detail.title, '插件书一');
      expect(detail.synopsis, '简介');
      expect(detail.extra['作者'], '作者甲');
      expect(detail.episodes.length, 2);
      expect(detail.episodes.first.title, '第一章');

      final source = await client.playSource(detail.episodes.first);
      expect(source.url, startsWith('novel://'));
      final payload =
          jsonDecode(source.url.substring('novel://'.length)) as Map;
      expect(payload['title'], '第一章');
      expect(payload['content'], contains('正文段落。'));
      expect(payload['content'], contains('第二段。'));

      expect(
        calls,
        containsAllInOrder([
          'meta',
          'discover',
          'search',
          'detail',
          'chapters',
          'chapters',
          'content',
        ]),
      );
    });

    test(
      '只声明 search/detail/chapters/content：searchOnly，目录不撞 discover',
      () async {
        final calls = <String>[];
        final client = PluginContentClient(
          _plugin(['search', 'detail', 'chapters', 'content']),
          invokeOverride: (op, request) async {
            calls.add(op);
            if (op == 'search') {
              return {
                'items': [
                  {'bookId': 'b7', 'title': '搜到的书'},
                ],
                'hasMore': false,
              };
            }
            throw StateError('unexpected op $op');
          },
        );
        expect(client.searchOnly, isTrue);
        final categories = await client.categories();
        expect(categories.single.id, 'search');
        expect(categories.single.name, '搜索');
        final page = await client.catalog('search', 1);
        expect(page.items, isEmpty);
        expect(page.hasMore, isFalse);
        expect(calls, isEmpty);
        final found = await client.search('搜到的书');
        expect(found.single.title, '搜到的书');
        expect(calls, ['search']);
      },
    );

    test('未声明 search 能力搜索回空、不假调用', () async {
      var called = false;
      final client = PluginContentClient(
        _plugin(['discover']),
        invokeOverride: (op, request) async {
          called = true;
          return {};
        },
      );
      expect(await client.search('x'), isEmpty);
      expect(called, isFalse);
    });

    test('meta 探测失败退单分类，discover 照常', () async {
      final client = PluginContentClient(
        _plugin(['discover']),
        invokeOverride: (op, request) async {
          if (op == 'meta') throw StateError('UNSUPPORTED_OP');
          return {
            'items': [
              {'bookId': 'b9', 'title': '书九'},
            ],
            'hasMore': false,
          };
        },
      );
      final categories = await client.categories();
      expect(categories.single.name, '全部');
      final page = await client.catalog('all', 1);
      expect(page.items.single.title, '书九');
      expect(page.hasMore, isFalse);
    });

    test('目录为空诚实报错', () async {
      final client = PluginContentClient(
        _plugin(['detail', 'chapters']),
        invokeOverride: (op, request) async => op == 'detail'
            ? {'title': '空书'}
            : {'chapters': const [], 'hasMore': false},
      );
      expect(
        () => client.detail('wasm:org.demo.books:bx'),
        throwsA(isA<StateError>()),
      );
    });

    test('DramaSiteItem 形状与原有书源同口径', () {
      const item = DramaSiteItem(
        id: 'wasm:org.demo.books:b1',
        title: 't',
        cover: '',
      );
      expect(item.isFolder, isFalse);
    });
  });
}
