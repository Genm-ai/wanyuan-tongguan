import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/widgets/home_shuffle_rail.dart';

/// 2026-12-14 用户令：登录了网盘才推荐其刮削内容，
/// 没登录不推荐；各网盘分别判，站点推荐不受影响。
void main() {
  MediaItem item(String id, String source) => MediaItem(
    id: id,
    title: id,
    cover: '',
    author: '',
    badge: '',
    ep: '',
    kind: 'video',
    seriesId: id,
    source: source,
  );

  final items = [
    item('站片', 'engine:site1'),
    item('115片', 'engine:cloud:pan115'),
    item('光鸭片', 'engine:cloud:guangya'),
    item('PikPak片', 'engine:cloud:pikpak'),
  ];

  test('没登录任何网盘：刮削条目全不推荐，站点条目保留', () {
    final out = filterRecommendByLoggedInDrives(items, const {});
    expect(out.map((e) => e.id), ['站片']);
  });

  test('只登录 115：只推荐 115 刮削，未登录盘不推荐', () {
    final out = filterRecommendByLoggedInDrives(items, const {'pan115'});
    expect(out.map((e) => e.id), ['站片', '115片']);
  });

  test('登录多盘：各盘分别判，已登录的都推荐', () {
    final out = filterRecommendByLoggedInDrives(
      items,
      const {'guangya', 'pikpak'},
    );
    expect(out.map((e) => e.id), ['站片', '光鸭片', 'PikPak片']);
  });
}
