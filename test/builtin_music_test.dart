import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_music.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/source_registry.dart';

void main() {
  test('内置音乐源恒三家且类型为音乐', () {
    expect(builtinMusicEntries.length, 3);
    expect(
      builtinMusicEntries.map((e) => e.name),
      containsAll(['酷我音乐', '网易云音乐', '洛雪音源']),
    );
    for (final entry in builtinMusicEntries) {
      expect(entry.contentType, ContentType.music);
      expect(isBuiltinMusicSite(entry.id), isTrue);
      expect(builtinMusicClientFor(entry.id), isNotNull);
    }
    expect(builtinMusicClientFor('seed_x'), isNull);
  });

  test('酷我单引号伪 JSON 解析出歌名歌手封面', () {
    const body =
        "{'abslist':[{'ARTIST':'周杰伦','ALBUM':'叶惠美',"
        "'MUSICRID':'MUSIC_12345','SONGNAME':'晴天',"
        "'web_albumpic_short':'120/abc.jpg'},"
        "{'ARTIST':'林俊杰','ALBUM':'',"
        "'MUSICRID':'MUSIC_678','SONGNAME':'江南',"
        "'web_albumpic_short':''}]}";
    final items = parseKuwoSearch(body);
    expect(items.length, 2);
    expect(items.first.id, '12345');
    expect(items.first.title, '晴天');
    expect(items.first.remark, contains('周杰伦'));
    expect(
      items.first.cover,
      'https://img1.kuwo.cn/star/albumcover/120/abc.jpg',
    );
    expect(items.last.title, '江南');
  });

  test('网易云搜索 JSON 解析', () {
    const body =
        '{"result":{"songs":[{"id":999,"name":"起风了",'
        '"artists":[{"name":"买辣椒也用券"}],'
        '"album":{"picUrl":"https://p1.music.126.net/x.jpg"}}]}}';
    final items = parseNeteaseSearch(body);
    expect(items.single.id, '999');
    expect(items.single.title, '起风了');
    expect(items.single.remark, '买辣椒也用券');
    expect(items.single.cover, contains('music.126.net'));
  });

  test('酷我目录搜索取流走注入 fetcher', () async {
    final urls = <String>[];
    final client = BuiltinMusicClient(
      builtinMusicKuwoId,
      fetcher: (uri, headers) async {
        urls.add(uri.toString());
        if (uri.host.contains('antiserver')) {
          // response=res 回 mp3 字节流、response=url 才回直链
          // 文本；写错参数酷我点歌恒播放出错（2026-12-16 报）。
          expect(uri.queryParameters['response'], 'url');
          return 'https://example.com/a.mp3';
        }
        if (uri.path.contains('playUrl')) {
          return '{"success":false,"message":"The request is illegal!"}';
        }
        return "{'abslist':[{'ARTIST':'歌手','MUSICRID':'MUSIC_42',"
            "'SONGNAME':'歌','web_albumpic_short':''}]}";
      },
    );
    final categories = await client.categories();
    expect(categories.first.name, '热歌');
    final page = await client.catalog('hot', 1);
    expect(page.items.single.title, '歌');
    final found = await client.search('歌');
    expect(found.single.id, '42');
    final source = await client.playSource(
      const DramaSiteEpisode(videoId: '42', title: '歌'),
    );
    expect(source.url, 'https://example.com/a.mp3');
    expect(urls.any((u) => u.contains('search.kuwo.cn')), isTrue);
  });

  test('网易云取流为官方外链', () async {
    final urls = <String>[];
    final client = BuiltinMusicClient(
      builtinMusicNeteaseId,
      fetcher: (uri, headers) async {
        urls.add(uri.toString());
        return '{"result":{"songs":[{"id":123,"name":"歌",'
            '"artists":[{"name":"歌手"}],"album":{"picUrl":""}}]}}';
      },
    );
    final found = await client.search('歌');
    expect(found.single.id, '123');
    // /web 端点现回加密字符串，明文搜索走 /api/search/get。
    expect(urls.single, contains('/api/search/get?'));
    expect(urls.single, isNot(contains('/api/search/get/web')));
    final source = await client.playSource(
      const DramaSiteEpisode(videoId: '123', title: '歌'),
    );
    expect(source.url, 'https://music.163.com/song/media/outer/url?id=123.mp3');
  });

  test('酷我播放地址解析纯文本兜底', () {
    expect(
      parseKuwoPlayUrl('https://example.com/b.mp3\n'),
      'https://example.com/b.mp3',
    );
    expect(parseKuwoPlayUrl('{"code":404}'), '');
  });
}
