import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/audio_history.dart';
import 'package:fqapp/services/drama_site_play.dart';

MediaItem item({
  required String id,
  String source = '',
  String? seriesId,
  String kind = 'film',
}) => MediaItem(
  id: id,
  title: '片名',
  cover: '',
  author: '',
  badge: '',
  ep: '',
  kind: kind,
  source: source,
  seriesId: seriesId,
);

void main() {
  group('engineItemRef 站 id 带冒号（12.92 记忆核查）', () {
    test('网盘收藏 engine:cloud:<盘> 解析出完整站 id', () {
      final ref = engineItemRef(
        item(
          id: 'engine:cloud:pan115:pan115:file1',
          source: 'engine:cloud:pan115',
          seriesId: 'pan115:file1',
        ),
      );
      expect(ref?.siteId, 'cloud:pan115');
      expect(ref?.seriesId, 'pan115:file1');
    });

    test('网盘历史自动入架（id 是 dramaId、source 带站）', () {
      final ref = engineItemRef(
        item(id: 'pan115:file1', source: 'engine:cloud:pan115'),
      );
      expect(ref?.siteId, 'cloud:pan115');
      expect(ref?.seriesId, 'pan115:file1');
    });

    test('seriesId 丢了从 id 拆（网盘形）', () {
      final ref = engineItemRef(
        item(
          id: 'engine:cloud:pikpak:pikpak:f2',
          source: 'engine:cloud:pikpak',
        ),
      );
      expect(ref?.siteId, 'cloud:pikpak');
      expect(ref?.seriesId, 'pikpak:f2');
    });

    test('本地库 localdb:<键> 两段站 id', () {
      final ref = engineItemRef(
        item(
          id: 'engine:localdb:abc:vod9',
          source: 'engine:localdb:abc',
          seriesId: 'vod9',
        ),
      );
      expect(ref?.siteId, 'localdb:abc');
      expect(ref?.seriesId, 'vod9');
    });

    test('jar 站三段 id 不截断（飞卢听书收藏重开）', () {
      final ref = engineItemRef(
        item(
          id: 'engine:jar:zakatv:go_tingshu:book9',
          source: 'engine:jar:zakatv:go_tingshu',
        ),
      );
      expect(ref?.siteId, 'jar:zakatv:go_tingshu');
      expect(ref?.seriesId, 'book9');
    });

    test('plugin 区行 id 不截断（plugin:seed / plugin:jar）', () {
      final seed = engineItemRef(
        item(
          id: 'engine:plugin:seed_abc:book1',
          source: 'engine:plugin:seed_abc',
        ),
      );
      expect(seed?.siteId, 'plugin:seed_abc');
      expect(seed?.seriesId, 'book1');
      final jar = engineItemRef(
        item(
          id: 'engine:plugin:jar:zakatv:go_tingshu:book2',
          source: 'engine:plugin:jar:zakatv:go_tingshu',
        ),
      );
      expect(jar?.siteId, 'plugin:jar:zakatv:go_tingshu');
      expect(jar?.seriesId, 'book2');
    });

    test('书架老坏记录 id 带 audio: 作用域前缀照样认站（飞卢听书实报）', () {
      final ref = engineItemRef(
        item(
          id: 'audio:engine:jar:zakatv:go_tingshu:https://ts.faloo.com/listen/2',
          source: 'fanqie',
          kind: 'audio',
        ),
      );
      expect(ref?.siteId, 'jar:zakatv:go_tingshu');
      expect(ref?.seriesId, 'https://ts.faloo.com/listen/2');
    });

    test('普通站 id 不受影响', () {
      final ref = engineItemRef(
        item(id: 'engine:site-a:book1', source: 'engine:site-a'),
      );
      expect(ref?.siteId, 'site-a');
      expect(ref?.seriesId, 'book1');
    });
  });

  group('听书续听集号判定（历史落 episode/chapterId）', () {
    final chapters = [
      Chapter(itemId: 'c1', title: '第1集', volumeName: ''),
      Chapter(itemId: 'c2', title: '第2集', volumeName: ''),
      Chapter(itemId: 'c3', title: '第3集', volumeName: ''),
    ];

    test('chapterId 优先于下标', () {
      expect(
        resumeAudioChapterIndex({
          'kind': 'audio',
          'chapterId': 'c3',
          'episode': 0,
          'position': 120,
        }, chapters),
        2,
      );
    });

    test('无 chapterId 用 episode 下标', () {
      expect(
        resumeAudioChapterIndex({
          'kind': 'audio',
          'episode': 1,
          'position': 30,
        }, chapters),
        1,
      );
    });
  });
}
