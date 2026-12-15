/// 网盘刮削专用日志（2026-12-12 用户令）：每条刮削结果都
/// 落盘，未识别必须带原始文件名与原因；设置页可导出 TXT。
///
/// 与应用日志分开存，避免普通日志轮换把刮削记录挤掉。文件
/// 放在应用支持目录 `logs/pan_scrape.log`，单文件上限 2 MiB，
/// 超限保留尾部约 1.5 MiB（滚动删旧）；另有条数上限 10000。
/// 写入串行化且失败静默，绝不反噬刮削本身。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../services/app_log.dart';

/// 日志里当前仍未识别的条目数（2026-12-15 未识别 511
/// 定根）：旧口径数全部历史行，同条目重刮多次、后来刮成
/// 的旧行都算进去，数字只涨不落、与墙上实况对不上。改按
/// item 取最新一条结果，最新仍是 unidentified 才计数。
int panScrapeLogUnidentifiedCount(String text) {
  final latestByItem = <String, String>{};
  for (final line in text.split('\n')) {
    if (!line.contains(' | result=')) continue;
    String? result;
    String? item;
    for (final field in line.split(' | ')) {
      if (field.startsWith('result=')) {
        result = field.substring('result='.length);
      } else if (field.startsWith('item=')) {
        item = field.substring('item='.length);
      }
    }
    if (result == null || item == null || item.isEmpty) continue;
    latestByItem[item] = result;
  }
  return latestByItem.values.where((r) => r == 'unidentified').length;
}

class PanScrapeLog {
  PanScrapeLog({
    Future<Directory> Function()? directoryProvider,
    DateTime Function()? now,
    this.maxBytes = 2 * 1024 * 1024,
    this.keepBytes = 1536 * 1024,
    this.maxEntries = 10000,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectory,
       _now = now ?? DateTime.now;

  static final PanScrapeLog instance = PanScrapeLog();
  static const fileName = 'pan_scrape.log';

  final Future<Directory> Function() _directoryProvider;
  final DateTime Function() _now;
  final int maxBytes;
  final int keepBytes;
  final int maxEntries;

  Future<void> _pending = Future<void>.value();
  File? _file;

  /// 本进程内已记签名（12.92 去重）：同条目同结果重复记账
  /// 直接跳过——墙重建/队列重试不该把日志刷成 9 条一样。
  final _seenSignatures = <String>{};

  static Future<Directory> _defaultDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/${AppLog.logDirName}');
  }

  Future<File> _resolveFile() async {
    final existing = _file;
    if (existing != null) return existing;
    final dir = await _directoryProvider();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return _file = File('${dir.path}/$fileName');
  }

  /// 记一条刮削结果。字段用 `key=value` 形式，值里的换行与
  /// 分隔符转义，保证一条记录永远只占一行、导出后可检索。
  Future<void> record({
    required String providerId,
    required String itemKey,
    required String rawName,
    required String result,
    String kind = '',
    String code = '',
    String title = '',
    List<String> actresses = const [],
    String categoryId = '',
    List<String> visitedSites = const [],
    bool fromCache = false,
    bool complete = false,
    String reason = '',
  }) {
    final signature = '$itemKey|$result|$code|$title|$reason';
    if (!_seenSignatures.add(signature)) return Future<void>.value();
    if (_seenSignatures.length > 20000) _seenSignatures.clear();
    final line = formatRecord(
      time: _now(),
      providerId: providerId,
      itemKey: itemKey,
      rawName: rawName,
      result: result,
      kind: kind,
      code: code,
      title: title,
      actresses: actresses,
      categoryId: categoryId,
      visitedSites: visitedSites,
      fromCache: fromCache,
      complete: complete,
      reason: reason,
    );
    final step = _pending.then((_) => _append(line)).catchError((Object _) {});
    _pending = step;
    return step;
  }

  static String formatRecord({
    required DateTime time,
    required String providerId,
    required String itemKey,
    required String rawName,
    required String result,
    String kind = '',
    String code = '',
    String title = '',
    List<String> actresses = const [],
    String categoryId = '',
    List<String> visitedSites = const [],
    bool fromCache = false,
    bool complete = false,
    String reason = '',
  }) {
    String field(String key, Object? value) {
      // 乱码清洗（12.92）：替换字符/控制字符不进日志，
      // reason=� 这类导出乱码在源头堵住。
      final text = '${value ?? ''}'
          .replaceAll('\uFFFD', '')
          .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '')
          .replaceAll('\\', r'\\')
          .replaceAll('\r', r'\r')
          .replaceAll('\n', r'\n')
          .replaceAll('|', r'\|');
      return '$key=$text';
    }

    return [
      time.toIso8601String(),
      field('result', result),
      field('provider', providerId),
      field('item', itemKey),
      field('name', rawName),
      if (kind.isNotEmpty) field('kind', kind),
      if (code.isNotEmpty) field('code', code),
      if (title.isNotEmpty) field('title', title),
      if (actresses.isNotEmpty) field('actresses', actresses.join(',')),
      if (categoryId.isNotEmpty) field('category', categoryId),
      if (visitedSites.isNotEmpty) field('sites', visitedSites.join(',')),
      field('cache', fromCache ? 1 : 0),
      field('complete', complete ? 1 : 0),
      if (reason.isNotEmpty) field('reason', reason),
    ].join(' | ');
  }

  Future<void> _append(String line) async {
    final file = await _resolveFile();
    await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    await _trimIfNeeded(file);
  }

  Future<void> _trimIfNeeded(File file) async {
    if (!file.existsSync()) return;
    final size = file.lengthSync();
    if (size <= maxBytes) {
      // 条数上限也要守；每行至少 60+ 字节，文件还小就不必
      // 每追加一条全量读行数（旧版 O(n²) 拖慢刮削记账）。
      if (size < maxEntries * 48) return;
      final lines = await file.readAsLines();
      if (lines.length <= maxEntries) return;
      await _rewrite(file, lines.sublist(lines.length - maxEntries));
      return;
    }
    final bytes = await file.readAsBytes();
    var start = bytes.length - keepBytes;
    if (start < 0) start = 0;
    // 从下一个完整行开始，避免留下半行/坏 UTF-8。
    while (start < bytes.length && bytes[start] != 0x0A) {
      start++;
    }
    if (start < bytes.length) start++;
    var text = utf8.decode(bytes.sublist(start), allowMalformed: true);
    var lines = text.split('\n').where((e) => e.isNotEmpty).toList();
    if (lines.length > maxEntries) {
      lines = lines.sublist(lines.length - maxEntries);
    }
    await _rewrite(file, lines);
  }

  Future<void> _rewrite(File file, List<String> lines) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      lines.isEmpty ? '' : '${lines.join('\n')}\n',
      flush: true,
    );
    await tmp.rename(file.path);
  }

  /// 等待已排队写入完成（导出前调用）。
  Future<void> flush() => _pending;

  /// 读全部日志文本；没文件回空串。
  Future<String> readText() async {
    await flush();
    try {
      final file = await _resolveFile();
      if (!file.existsSync()) return '';
      return utf8.decode(await file.readAsBytes(), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  /// 导出正文：带导出时间、总条数与未识别条数，方便用户
  /// 一眼核对未识别是否都记进来了。
  Future<String> exportText() async {
    final body = await readText();
    final lines = body.split('\n').where((e) => e.trim().isNotEmpty).toList();
    final unidentified = panScrapeLogUnidentifiedCount(body);
    final ads = lines.where((e) => e.contains('| result=ad |')).length;
    return '鸿蒙视界网盘刮削日志\n'
        '导出时间：${_now().toIso8601String()}\n'
        '总条数：${lines.length}\n'
        '未识别：$unidentified 条\n'
        '判广告：$ads 条\n'
        '说明：result=identified 已识别，result=partial 部分识别，'
        'result=unidentified 未识别（reason 为原因），result=ad 判广告，'
        'result=error 请求失败待重试。\n\n'
        '$body';
  }
}
