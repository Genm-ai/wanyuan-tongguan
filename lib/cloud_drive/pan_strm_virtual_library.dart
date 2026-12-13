import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../services/db_write_gate.dart';
import 'pan_actress_works.dart';
import 'pan_media_wall.dart';
import 'pan_scrape_actress.dart' show panActressNameKeys;
import 'pan_scrape_archive.dart' show panCategoryLabel;

/// 网盘 .strm 虚拟分类库（2026-12-12 用户令，12.89）：
/// 刮削到的视频生成 .strm 式虚拟条目，按刮削真实类别
/// （类别/女优/片商）组织，存进 app 本地数据库
/// `pan_strm_virtual.db` 的 `strm_entries` 表——与导入库
/// 同体系同显示，但**不改写导入库原文件**（只读口径与
/// 凡人/火蚁共享库不单边改动都不破），也**不移动、不
/// 改名网盘真实文件**，纯虚拟组织。
///
/// 条目 `strm_uri` 形如 `cloud://<网盘>/<条目id>`，指向
/// 网盘文件；点开走既有种条目直达详情路解析网盘直链播
/// （与墙卡/首页推荐同一路），文件已删/未登录时详情侧
/// 诚实报错。同步是全量重建：刮削新增自动进、已删文件
/// 的死条目自动清，不留悬空指向。重启后条目在库里仍在。
class PanStrmVirtualEntry {
  const PanStrmVirtualEntry({
    required this.itemKey,
    required this.providerId,
    required this.itemId,
    required this.fileName,
    required this.title,
    required this.cover,
    required this.categoryId,
    required this.actresses,
    required this.maker,
    required this.code,
  });

  final String itemKey;
  final String providerId;
  final String itemId;
  final String fileName;
  final String title;
  final String cover;
  final String categoryId;
  final List<String> actresses;
  final String maker;
  final String code;

  String get categoryLabel => panCategoryLabel(categoryId);

  /// .strm 播放链接（2026-12-14 女优作品批定形）：
  /// `cloud://<网盘id>/<文件id>`，文件 id 做 URI 编码。
  /// 播放时按 [panParseStrmUri] 解析回网盘＋文件，走既有
  /// 种条目直达详情链取网盘直链，播放器跟随 302 跳转到
  /// CDN 直链（与网盘里真实 .strm 读网址播同一口径）；
  /// 线路名显具体网盘、断链重取沿用 12.110。此前拼的是
  /// dramaId 全形（cloud://pan115/pan115:<文件>），网盘
  /// id 重复、解析不回文件 id。
  String get strmUri =>
      'cloud://$providerId/${Uri.encodeComponent(panStrmFileIdOf(providerId, itemId))}';

  Map<String, Object?> toRow(int updatedAtMs) => {
    'item_key': itemKey,
    'provider_id': providerId,
    'item_id': itemId,
    'file_name': fileName,
    'title': title,
    'cover': cover,
    'category_id': categoryId,
    'category_label': categoryLabel,
    'actresses': jsonEncode(actresses),
    'maker': maker,
    'code': code,
    'strm_uri': strmUri,
    'updated_at': updatedAtMs,
  };
}

/// 条目 id → 网盘文件 id：墙条目 itemId 有 dramaId 形
/// （`<网盘>:<文件id>`）与裸文件 id 形两种，strm 链接
/// 只带文件 id 本身。
String panStrmFileIdOf(String providerId, String itemId) {
  var id = itemId;
  if (id.startsWith('cloud:')) id = id.substring('cloud:'.length);
  final prefix = '$providerId:';
  if (id.startsWith(prefix)) id = id.substring(prefix.length);
  return id;
}

/// 解析 .strm 播放链接回（网盘 id, 文件 id）；不是
/// cloud:// 形或缺段回 null（调用方诚实报错，不猜）。
(String, String)? panParseStrmUri(String uri) {
  final parsed = Uri.tryParse(uri);
  if (parsed == null || parsed.scheme != 'cloud') return null;
  final providerId = parsed.host;
  final segments = parsed.pathSegments.where((e) => e.isNotEmpty).toList();
  if (providerId.isEmpty || segments.isEmpty) return null;
  return (providerId, segments.join('/'));
}

/// 从组墙数据生成虚拟条目（纯函数）：刮到成果的视频全
/// 进；另加女优关联到的未刮到番号视频（2026-12-14：
/// 刮削演员要关联网盘里面的番号生成 strm——未识别的番
/// 号文件也是她的作品，不能因为没刮到资料就没 strm）。
/// actresses 用关联层富集（meta 没女优/写文件夹原名变
/// 体的，补规范名），女优维度才挂得上；存量记录组墙时
/// 直接补，不重刮网盘。按 identityKey 去重，女优本人
/// 文件夹卡不进（她是人不是作品）。
List<PanStrmVirtualEntry> buildPanStrmVirtualEntries(PanMediaWallData wall) {
  final actressNames = panActressNamesByWorkKey(wall);
  final seen = <String>{};
  final out = <PanStrmVirtualEntry>[];
  void add(PanMediaWallEntry entry, {required bool actressWork}) {
    if (entry.isFolder ||
        entry.fileName.isEmpty ||
        panIsActressPersonEntry(entry) ||
        !seen.add(entry.identityKey)) {
      return;
    }
    final names = <String>[...?entry.meta?.actresses];
    for (final name in actressNames[entry.itemKey] ?? const <String>[]) {
      if (!names.contains(name)) names.add(name);
    }
    out.add(
      PanStrmVirtualEntry(
        itemKey: entry.itemKey,
        providerId: entry.providerId,
        itemId: entry.itemId,
        fileName: entry.fileName,
        title: entry.title,
        cover: entry.cover,
        categoryId: actressWork && !entry.scraped
            ? 'actress'
            : entry.categoryId,
        actresses: names,
        maker: entry.meta?.maker ?? '',
        code: panWorkCodeOf(entry),
      ),
    );
  }

  for (final entry in [
    ...wall.recent,
    for (final group in wall.groups) ...group.entries,
  ]) {
    if (entry.scraped) {
      add(entry, actressWork: actressNames.containsKey(entry.itemKey));
    }
  }
  for (final entry in wall.unidentified) {
    if (actressNames.containsKey(entry.itemKey)) {
      add(entry, actressWork: true);
    }
  }
  return out;
}

/// 虚拟分类分组（纯函数）：类别/女优/片商三维度，只出
/// 数据里真有的组，不编维度。
Map<String, List<PanStrmVirtualEntry>> groupPanStrmVirtualEntries(
  List<PanStrmVirtualEntry> entries, {
  required String dimension,
}) {
  final groups = <String, List<PanStrmVirtualEntry>>{};
  for (final entry in entries) {
    final keys = switch (dimension) {
      'actress' => entry.actresses,
      'maker' => entry.maker.isEmpty ? const <String>[] : [entry.maker],
      _ => [entry.categoryLabel],
    };
    for (final key in keys) {
      if (key.trim().isEmpty) continue;
      groups.putIfAbsent(key, () => []).add(entry);
    }
  }
  return groups;
}

/// app 本地虚拟分类库（sqflite，独立库文件，不碰导入库）。
class PanStrmVirtualLibrary {
  PanStrmVirtualLibrary._();
  static final PanStrmVirtualLibrary instance = PanStrmVirtualLibrary._();

  static const dbName = 'pan_strm_virtual.db';
  static const tableName = 'strm_entries';

  Database? _db;

  /// 分类/番号索引（v2）：虚拟分类按 category_id 分组、
  /// 按 code 查条目时不全表扫。自有库直接加，不碰导入库。
  static Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_strm_category '
      'ON $tableName(category_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_strm_code ON $tableName(code)',
    );
  }

  Future<Database> _open() async {
    final existing = _db;
    if (existing != null) return existing;
    final db = await openDatabase(
      dbName,
      version: 2,
      // 多线程读写（2026-12-12 用户令）：app 自有库开 WAL，
      // 读连接不被写事务堵、写不被读堵（同连接仍由 sqflite
      // 插件串行，WAL 惠及将来分开的读连接与崩溃恢复）；
      // synchronous=NORMAL 是 WAL 下的常规档，批量写少刷盘；
      // cache_size 8MB 页缓存。导入库只读不碰 journal_mode，
      // 只自有库开。
      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA synchronous = NORMAL');
          await db.execute('PRAGMA cache_size = -8000');
          await db.execute('PRAGMA temp_store = MEMORY');
        } catch (_) {
          // 设不上不挡读写，只是不加速。
        }
      },
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE $tableName ('
          'item_key TEXT PRIMARY KEY, provider_id TEXT, item_id TEXT, '
          'file_name TEXT, title TEXT, cover TEXT, category_id TEXT, '
          'category_label TEXT, actresses TEXT, maker TEXT, code TEXT, '
          'strm_uri TEXT, updated_at INTEGER)',
        );
        await _createIndexes(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createIndexes(db);
      },
    );
    _db = db;
    return db;
  }

  /// 条目集指纹（纯函数，含 actresses/fileName——女优
  /// 关联补上时指纹必须变，存量库才重同步，2026-12-14；
  /// 此前不含这两项，关联修了库里还是旧的）：条目没变时同步整段跳过——此前
  /// 每次组墙都全表删+批量重插，刮削进行中墙频繁重组，
  /// sqflite 写事务与演员库读库抢同一条平台通道，演员库
  /// 首屏被堵转圈（12.90 用户报「读数据库变慢」定根之一）。
  static String entriesFingerprint(List<PanStrmVirtualEntry> entries) {
    var hash = 0x811c9dc5;
    void mix(String text) {
      for (final unit in text.codeUnits) {
        hash ^= unit;
        hash = (hash * 0x01000193) & 0x7fffffff;
      }
    }

    for (final entry in entries) {
      mix(
        '${entry.itemKey}|${entry.title}|${entry.cover}|'
        '${entry.categoryId}|${entry.maker}|${entry.code}|'
        '${entry.fileName}|${entry.actresses.join(',')};',
      );
    }
    return '${entries.length}:$hash';
  }

  static const _fingerprintKey = 'pan_strm_virtual_fingerprint_v1';
  String? _lastFingerprint;

  /// 全量同步：以当前刮削成果为准重建表（新增进、已删清）。
  /// 指纹没变直接跳过（不打开库、不写事务）。失败静默
  /// （虚拟库是组织层，不挡墙面与播放）。
  Future<int> syncFromWall(PanMediaWallData wall) async {
    // 导入进行中让路（12.90）：不写、不更新指纹，下次组墙
    // 再同步，导入与演员库读不被批量写堵住。
    if (DbWriteGate.importRunning) return -2;
    try {
      final entries = buildPanStrmVirtualEntries(wall);
      final fingerprint = entriesFingerprint(entries);
      var known = _lastFingerprint;
      if (known == null) {
        final prefs = await SharedPreferences.getInstance();
        known = prefs.getString(_fingerprintKey);
        _lastFingerprint = known;
      }
      if (known == fingerprint) return entries.length;
      final db = await _open();
      final now = DateTime.now().millisecondsSinceEpoch;
      // 增量分片写（12.90 隔离）：不再全表删+整批重插的
      // 长写事务——只写新增/变化行、删消失行，每片 200
      // 行一个小事务、片间 await 让行，演员库读不被一整
      // 段写堵在 sqflite 队列后面。写只进本库文件
      // pan_strm_virtual.db，导入库原文件一个字节不碰。
      final existingRows = await db.query(
        tableName,
        columns: const [
          'item_key',
          'title',
          'cover',
          'category_id',
          'maker',
          'code',
          'file_name',
          'actresses',
        ],
      );
      final existing = <String, String>{
        for (final row in existingRows)
          row['item_key'].toString():
              '${row['title']}|${row['cover']}|'
              '${row['category_id']}|${row['maker']}|${row['code']}|'
              '${row['file_name']}|${row['actresses']}',
      };
      final wantedKeys = <String>{};
      final upserts = <PanStrmVirtualEntry>[];
      for (final entry in entries) {
        wantedKeys.add(entry.itemKey);
        final signature =
            '${entry.title}|${entry.cover}|'
            '${entry.categoryId}|${entry.maker}|${entry.code}|'
            '${entry.fileName}|${jsonEncode(entry.actresses)}';
        if (existing[entry.itemKey] != signature) upserts.add(entry);
      }
      final deletes = [
        for (final key in existing.keys)
          if (!wantedKeys.contains(key)) key,
      ];
      const chunkSize = 200;
      for (var start = 0; start < deletes.length; start += chunkSize) {
        final chunk = deletes.skip(start).take(chunkSize).toList();
        await db.transaction((txn) async {
          final batch = txn.batch();
          for (final key in chunk) {
            batch.delete(tableName, where: 'item_key = ?', whereArgs: [key]);
          }
          await batch.commit(noResult: true);
        });
      }
      for (var start = 0; start < upserts.length; start += chunkSize) {
        final chunk = upserts.skip(start).take(chunkSize);
        await db.transaction((txn) async {
          final batch = txn.batch();
          for (final entry in chunk) {
            batch.insert(
              tableName,
              entry.toRow(now),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        });
      }
      _lastFingerprint = fingerprint;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_fingerprintKey, fingerprint);
      } catch (_) {
        // 指纹落盘失败只影响下次冷启多同步一轮。
      }
      return entries.length;
    } catch (_) {
      return -1;
    }
  }

  /// 按女优名读她的 strm 作品条目（名字变体按比对键
  /// 认，假名折叠/罗马音互通）：库里 actresses 是关联
  /// 富集后的规范名，读侧同口径。读不到回空，不抛错。
  Future<List<PanStrmVirtualEntry>> entriesForActress(String name) async {
    final keys = panActressNameKeys(name);
    if (keys.isEmpty) return const [];
    try {
      final db = await _open();
      final rows = await db.query(tableName);
      final out = <PanStrmVirtualEntry>[];
      for (final row in rows) {
        List<String> actresses;
        try {
          actresses = [
            for (final e
                in jsonDecode(row['actresses']?.toString() ?? '[]') as List)
              e.toString(),
          ];
        } catch (_) {
          actresses = const [];
        }
        final hit = actresses.any(
          (a) => panActressNameKeys(a).intersection(keys).isNotEmpty,
        );
        if (!hit) continue;
        out.add(
          PanStrmVirtualEntry(
            itemKey: row['item_key']?.toString() ?? '',
            providerId: row['provider_id']?.toString() ?? '',
            itemId: row['item_id']?.toString() ?? '',
            fileName: row['file_name']?.toString() ?? '',
            title: row['title']?.toString() ?? '',
            cover: row['cover']?.toString() ?? '',
            categoryId: row['category_id']?.toString() ?? '',
            actresses: actresses,
            maker: row['maker']?.toString() ?? '',
            code: row['code']?.toString() ?? '',
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<int> count() async {
    try {
      final db = await _open();
      final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM $tableName');
      return (rows.first['c'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return -1;
    }
  }
}
