// 短剧区原生站真网全检探针（2026-12-14 用户令逐站检查）。
// 默认跳过：flutter test test/drama_live_check_probe_test.dart --run-skipped
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/hgtv_content.dart';
import 'package:fqapp/services/huangju_content.dart';
import 'package:fqapp/services/original_site_content.dart';
import 'package:fqapp/services/yeguo_content.dart';

const _liveSkip = 'live network probe: run with --run-skipped';

Future<Map<String, Object?>> _check(
  String id,
  DramaSiteContentClient client,
) async {
  final out = <String, Object?>{'site': id};
  try {
    final cats = await client.categories().timeout(
      const Duration(seconds: 240),
    );
    out['cats'] = cats.map((c) => '${c.id}:${c.name}').take(12).toList();
    final tid = cats.isEmpty ? 'all' : cats.first.id;
    final page = await client
        .catalog(tid, 1)
        .timeout(const Duration(seconds: 240));
    out['cat_list'] = page.items.length;
    out['has_more'] = page.hasMore;
    if (page.items.isEmpty) return out;
    final first = page.items.first;
    out['first'] = {'id': first.id, 'title': first.title, 'cover': first.cover.isNotEmpty};
    final detail = await client
        .detail(first.id)
        .timeout(const Duration(seconds: 240));
    out['detail'] = {
      'title': detail.title,
      'eps': detail.episodes.length,
      'cover': detail.cover.isNotEmpty,
    };
    if (detail.episodes.isEmpty) return out;
    final src = await client
        .playSource(detail.episodes.first)
        .timeout(const Duration(seconds: 240));
    out['play_url'] = src.url.length > 160 ? src.url.substring(0, 160) : src.url;
    // 流头探活
    try {
      final resp = await http
          .get(
            Uri.parse(src.url),
            headers: {'Range': 'bytes=0-2047', ...src.headers},
          )
          .timeout(const Duration(seconds: 180));
      out['stream'] = {
        'code': resp.statusCode,
        'ct': resp.headers['content-type'],
        'head': resp.body.length > 40 ? resp.body.substring(0, 40) : resp.body,
      };
    } catch (e) {
      out['stream_err'] = '$e';
    }
    final kw = first.title.length >= 2 ? first.title.substring(0, 2) : first.title;
    try {
      final sr = await client.search(kw).timeout(const Duration(seconds: 180));
      out['search_list'] = sr.length;
    } catch (e) {
      out['search_err'] = '$e';
    }
  } catch (e) {
    out['err'] = '$e';
  }
  return out;
}

void main() {
  // flutter_test 默认 mock HttpClient 全回 400，真网探针必须摘掉。
  HttpOverrides.global = null;
  final clients = <String, DramaSiteContentClient Function()>{
    'original': OriginalContentClient.new,
    'hongguo': HongguoContentClient.new,
    'hgtv': HgtvContentClient.new,
    'hgtvmirror': HgtvMirrorContentClient.new,
    'huangdou': HuangdouContentClient.new,
    'huangdou_yh': HuangdouContentClient.new,
    'huangju': HuangjuContentClient.new,
    'yeguo': YeguoContentClient.new,
    'yaguo': YaguoContentClient.new,
    'maoguo': MaoguoContentClient.new,
    'fanguo': FanguoContentClient.new,
    'guanguo': GuanguoContentClient.new,
    'heguo': HeguoContentClient.new,
    'xingguo': XingguoContentClient.new,
    'niuguo': NiuguoContentClient.new,
    'huaguo': () => MaccmsContentClient('huaguo', 'https://www.zywest263.com'),
    'faguo': () => MaccmsContentClient('faguo', 'https://www.xzyx168.com'),
    'wuguo': () => MaccmsContentClient('wuguo', 'https://www.duanju55.com'),
    'wangguo': () => MaccmsContentClient('wangguo', 'https://www.duanju2.com'),
  };
  for (final entry in clients.entries) {
    test('live ${entry.key}', () async {
      final r = await _check(entry.key, entry.value());
      // ignore: avoid_print
      print('LIVECHECK ${jsonEncode(r)}');
    }, skip: _liveSkip, timeout: const Timeout(Duration(minutes: 20)));
  }
}
