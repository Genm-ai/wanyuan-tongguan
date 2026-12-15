/// 自动化离线发现列表多磁力站混合（2026-12-15 用户令
/// 「多磁力站点混合显示订阅，卡片进详情页获取磁力自动
/// 离线」）：此前发现只有 JavDB 最新一站。现 JavDB 最新
/// + JavPK 首页 + 1wk 首页 + LTXlib 首页四站并行取列表、
/// 轮流交错混合显示、同番号合并成一张卡（来源标注叠加，
/// 封面/作品 id/磁力条数互补），单站挂了其余站照常出卡、
/// 全挂才报错。LTXlib（ltxlib.dpdns.org，用户 2026-12-15
/// 指定加站）首页卡片链 /movie/{番号}，解析认锚卡与内嵌
/// JSON 两种形态；它同时在详情取磁力名单里。
/// 卡片结构口径照既有实证：JavPK 文章链 /article/*.html
/// 标题以 [番号] 打头、图片链同 href；1wk 帖子卡
/// div.post.grid、详情 /c/、span.time 带番号、正文 atob
/// 编码先解码。翻页各站 page 参数，站方忽略参数回同一页
/// 时靠番号去重判到底，不无限翻。
library;

import 'dart:async';

import '../actress/actress_adapter_http.dart' show ContentHttp;
import '../actress/actress_magnet_web_sources.dart'
    show MagnetWebFetch, javpkBaseUrl, ltxlibBaseUrl;
import '../actress/actress_models.dart' show canonicalAvCodeKey;
import '../actress/actress_onewk_web.dart' show onewkBaseUrl, onewkDecodeBlocks;
import '../actress/javdb_api.dart'
    show JavdbApiClient, JavdbMovie, javdbHtmlUnescape, javdbIsImageUrl;

/// 发现卡片（多站归一后的一部作品）。
class MpDiscoverItem {
  const MpDiscoverItem({
    required this.code,
    required this.title,
    this.cover = '',
    this.fallbackCover = '',
    this.releaseDate = '',
    this.hasCnsub = false,
    this.magnetsCount = 0,
    this.movieId = '',
    this.sourceLabels = const [],
  });
  final String code;
  final String title;
  final String cover;
  final String fallbackCover;
  final String releaseDate;
  final bool hasCnsub;

  /// 已知磁力条数（JavDB 列表自带；网页站列表没有此数，
  /// 0 只表示未知，详情页现取，不冒充暂无磁力——文案由
  /// 页面按来源区分）。
  final int magnetsCount;

  /// JavDB 作品 id（详情直取磁力用；网页站卡为空，详情
  /// 按番号多源现查）。
  final String movieId;

  /// 来源站展示名（同番号多站命中时叠加，如 JavDB·JavPK）。
  final List<String> sourceLabels;

  String get codeKey => canonicalAvCodeKey(code);
  String get sourceText => sourceLabels.join(' · ');

  MpDiscoverItem mergedWith(MpDiscoverItem other) {
    // 封面优先普通图床直链：JavDB 图床字节带 XOR 加密且
    // 常被回绝（129/130 实报发现卡与任务列表封面全占位），
    // 同番号其它站有普通封面时先用它，JavDB 图落备用位。
    final covers = <String>[
      cover,
      other.cover,
      fallbackCover,
      other.fallbackCover,
    ].where((c) => c.isNotEmpty).toSet().toList();
    final plain = covers.where((c) => !javdbIsImageUrl(c)).toList();
    final picked = plain.isNotEmpty
        ? plain.first
        : (covers.isEmpty ? '' : covers.first);
    final rest = covers.where((c) => c != picked).toList();
    return MpDiscoverItem(
      code: code,
      title: title.isNotEmpty ? title : other.title,
      cover: picked,
      fallbackCover: rest.isEmpty ? '' : rest.first,
      releaseDate: releaseDate.isNotEmpty ? releaseDate : other.releaseDate,
      hasCnsub: hasCnsub || other.hasCnsub,
      magnetsCount: magnetsCount > other.magnetsCount
          ? magnetsCount
          : other.magnetsCount,
      movieId: movieId.isNotEmpty ? movieId : other.movieId,
      sourceLabels: [
        ...sourceLabels,
        for (final s in other.sourceLabels)
          if (!sourceLabels.contains(s)) s,
      ],
    );
  }
}

MpDiscoverItem mpDiscoverFromJavdb(JavdbMovie m) => MpDiscoverItem(
  code: m.number,
  title: m.title,
  cover: m.poster,
  fallbackCover: m.thumbUrl.isNotEmpty && m.thumbUrl != m.poster
      ? m.thumbUrl
      : (m.previewImages.isEmpty ? '' : m.previewImages.first),
  releaseDate: m.releaseDate,
  hasCnsub: m.hasCnsub,
  magnetsCount: m.magnetsCount,
  movieId: m.id,
  sourceLabels: const ['JavDB'],
);

String _textOf(String html) => javdbHtmlUnescape(
  html.replaceAll(RegExp(r'<[^>]+>'), ' '),
).replaceAll(RegExp(r'\s+'), ' ').trim();

String _imgOf(String html) {
  final m = RegExp(
    r'''<img[^>]+(?:src|data-src|data-original)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(html);
  if (m == null) return '';
  final url = javdbHtmlUnescape(m.group(1)!.trim());
  return url.startsWith('http') ? url : '';
}

/// JavPK 列表解析（纯函数）：同文章的图片链与标题链合并，
/// 只认标题 [番号] 打头的卡，认不到番号不编卡。
List<MpDiscoverItem> javpkDiscoverOf(String html) {
  final byPath = <String, ({String code, String title, String cover})>{};
  final order = <String>[];
  for (final match in RegExp(
    r'''<a[^>]+href="(/article/[^"]+\.html)"[^>]*>([\s\S]*?)</a>''',
  ).allMatches(html)) {
    final path = match.group(1)!;
    final inner = match.group(2)!;
    final prev = byPath[path];
    if (prev == null) order.add(path);
    var code = prev?.code ?? '';
    var title = prev?.title ?? '';
    var cover = prev?.cover ?? '';
    if (cover.isEmpty) cover = _imgOf(inner);
    final text = _textOf(inner);
    final bracket = RegExp(
      r'^\[\s*([A-Za-z0-9][A-Za-z0-9-]*)\s*\]\s*(.*)$',
    ).firstMatch(text);
    if (bracket != null) {
      code = bracket.group(1)!;
      if (bracket.group(2)!.trim().isNotEmpty) {
        title = bracket.group(2)!.trim();
      }
    }
    byPath[path] = (code: code, title: title, cover: cover);
  }
  return [
    for (final path in order)
      if (byPath[path]!.code.isNotEmpty)
        MpDiscoverItem(
          code: byPath[path]!.code,
          title: byPath[path]!.title,
          cover: byPath[path]!.cover,
          sourceLabels: const ['JavPK'],
        ),
  ];
}

/// 1wk 列表解析（纯函数）：atob 块先解码；帖子卡里
/// span.time 带番号、/c/ 详情链、首图封面、标题取卡内
/// 最长锚文本（不含番号本身）。
List<MpDiscoverItem> onewkDiscoverOf(String rawHtml) {
  final html = onewkDecodeBlocks(rawHtml);
  final starts = RegExp(r'class="post grid"').allMatches(html).toList();
  final out = <MpDiscoverItem>[];
  for (var i = 0; i < starts.length; i++) {
    final begin = starts[i].start;
    final end = i + 1 < starts.length ? starts[i + 1].start : html.length;
    final block = html.substring(begin, end);
    if (!RegExp(r'href="/c/[^"]+"').hasMatch(block)) continue;
    var code = '';
    for (final span in RegExp(
      r'<span class="time">([^<]*)</span>',
    ).allMatches(block)) {
      final m = RegExp(
        r'([A-Za-z]{2,}[A-Za-z0-9]*-\d+)',
      ).firstMatch(span.group(1)!);
      if (m != null) {
        code = m.group(1)!.toUpperCase();
        break;
      }
    }
    if (code.isEmpty) continue;
    var title = '';
    for (final a in RegExp(r'<a[^>]+>([\s\S]*?)</a>').allMatches(block)) {
      final text = _textOf(a.group(1)!);
      if (text.length > title.length && text != code) title = text;
    }
    out.add(
      MpDiscoverItem(
        code: code,
        title: title,
        cover: _imgOf(block),
        sourceLabels: const ['1wk'],
      ),
    );
  }
  return out;
}

String _ltxAbs(String url) {
  final u = javdbHtmlUnescape(url.trim()).replaceAll(r'\/', '/');
  if (u.startsWith('http')) return u;
  if (u.startsWith('//')) return 'https:$u';
  if (u.startsWith('/')) return '$ltxlibBaseUrl$u';
  return '';
}

/// LTXlib 列表解析（纯函数）：首页卡片链 /movie/{番号}，
/// 锚内首图封面、文本「番号 标题 番号 ★评分 标题 演员 ·
/// 日期」取首段标题与日期；锚卡认不到时认内嵌 JSON 的
/// code/title/cover 字段。认不到番号不编卡。
List<MpDiscoverItem> ltxlibDiscoverOf(String html) {
  final out = <MpDiscoverItem>[];
  final seen = <String>{};
  void add(String code, String title, String cover, String date) {
    final c = code.trim().toUpperCase();
    if (c.isEmpty || !seen.add(canonicalAvCodeKey(c))) return;
    out.add(
      MpDiscoverItem(
        code: c,
        title: title.trim(),
        cover: _ltxAbs(cover),
        releaseDate: date,
        sourceLabels: const ['LTXlib'],
      ),
    );
  }

  for (final match in RegExp(
    r'''<a[^>]+href="(?:https?://[^"/]+)?/movie/([A-Za-z0-9][A-Za-z0-9-]*)[^"]*"[^>]*>([\s\S]*?)</a>''',
  ).allMatches(html)) {
    final code = match.group(1)!.toUpperCase();
    final inner = match.group(2)!;
    var text = _textOf(inner);
    if (text.toUpperCase().startsWith(code)) {
      text = text.substring(code.length).trim();
    }
    // 第二次出现番号/评分起是重复段，标题只取首段。
    final again = text.toUpperCase().indexOf(code);
    if (again > 0) text = text.substring(0, again).trim();
    final star = text.indexOf('★');
    if (star > 0) text = text.substring(0, star).trim();
    final date =
        RegExp(r'(\d{4}-\d{2}-\d{2})').allMatches(_textOf(inner)).lastOrNull
            ?.group(1) ??
        '';
    final img = RegExp(
      r'''<img[^>]+(?:src|data-src|data-original)\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(inner);
    add(code, text, img?.group(1) ?? '', date);
  }
  if (out.isNotEmpty) return out;

  final text = html.replaceAll(r'\/', '/');
  for (final match in RegExp(
    r'''"(?:code|number|vod_code)"\s*:\s*"([A-Za-z0-9][A-Za-z0-9-]*)"''',
  ).allMatches(text)) {
    final from = match.start - 400 < 0 ? 0 : match.start - 400;
    final to = match.end + 800 > text.length ? text.length : match.end + 800;
    final window = text.substring(from, to);
    String field(List<String> names) {
      for (final name in names) {
        final m = RegExp(
          '"$name"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"',
        ).firstMatch(window);
        if (m != null && m.group(1)!.isNotEmpty) {
          return javdbHtmlUnescape(m.group(1)!);
        }
      }
      return '';
    }

    add(
      match.group(1)!,
      field(const ['title', 'name']),
      field(const ['cover', 'poster', 'thumb', 'image', 'cover_url']),
      field(const ['release_date', 'date']),
    );
  }
  return out;
}

/// 多站混合：各站轮流交错出卡（不让一站霸屏），同番号
/// 合并一张（来源叠加、字段互补），保首次出现位置。
List<MpDiscoverItem> mpMergeDiscover(List<List<MpDiscoverItem>> perSource) {
  final out = <MpDiscoverItem>[];
  final indexByKey = <String, int>{};
  final maxLen = perSource.fold(0, (a, l) => l.length > a ? l.length : a);
  for (var i = 0; i < maxLen; i++) {
    for (final list in perSource) {
      if (i >= list.length) continue;
      final item = list[i];
      if (item.codeKey.isEmpty) continue;
      final at = indexByKey[item.codeKey];
      if (at == null) {
        indexByKey[item.codeKey] = out.length;
        out.add(item);
      } else {
        out[at] = out[at].mergedWith(item);
      }
    }
  }
  return out;
}

Future<String> _defaultFetch(String url) => ContentHttp()
    .get(
      url,
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) '
            'Chrome/126.0 Safari/537.36',
        'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
      },
    )
    .timeout(const Duration(seconds: 25));

/// 四站并行取一页发现列表。单站失败/超时只丢该站，
/// 其余照常混合；全站都失败才抛错让页面明示重试。
class MpMixedDiscover {
  MpMixedDiscover({
    Future<List<JavdbMovie>> Function(int page)? javdbLatest,
    MagnetWebFetch? fetch,
  }) : _javdbLatest =
           javdbLatest ?? ((page) => JavdbApiClient().latestMovies(page: page)),
       _fetch = fetch ?? _defaultFetch;

  final Future<List<JavdbMovie>> Function(int page) _javdbLatest;
  final MagnetWebFetch _fetch;

  Future<List<MpDiscoverItem>> loadPage(int page) async {
    var failures = 0;
    Future<List<MpDiscoverItem>> guard(
      Future<List<MpDiscoverItem>> Function() run,
    ) async {
      try {
        return await run().timeout(const Duration(seconds: 30));
      } catch (_) {
        failures++;
        return const [];
      }
    }

    final javpkUrl = page <= 1 ? '$javpkBaseUrl/' : '$javpkBaseUrl/?page=$page';
    final onewkUrl = page <= 1 ? '$onewkBaseUrl/' : '$onewkBaseUrl/?page=$page';
    final ltxUrl = page <= 1 ? '$ltxlibBaseUrl/' : '$ltxlibBaseUrl/?page=$page';
    final perSource = await Future.wait([
      guard(
        () async => [
          for (final m in await _javdbLatest(page))
            if (m.number.isNotEmpty) mpDiscoverFromJavdb(m),
        ],
      ),
      guard(() async => javpkDiscoverOf(await _fetch(javpkUrl))),
      guard(() async => onewkDiscoverOf(await _fetch(onewkUrl))),
      guard(() async => ltxlibDiscoverOf(await _fetch(ltxUrl))),
    ]);
    if (failures >= perSource.length) {
      throw StateError('磁力站列表全部加载失败');
    }
    return mpMergeDiscover(perSource);
  }
}
