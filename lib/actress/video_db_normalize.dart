import 'dart:io';

import 'package:sqflite/sqflite.dart';

/// 给内部工作库补的索引（大库上按 vod_id / 人物名查得动）。
/// 只 CREATE INDEX，不改任何一行数据。
const _videoDbIndexSql = <String>[
  'CREATE INDEX IF NOT EXISTS idx_va_vod ON video_actress(vod_id)',
  'CREATE INDEX IF NOT EXISTS idx_va_cate ON video_actress(cate_id)',
  'CREATE INDEX IF NOT EXISTS idx_vc_category ON video_category(main_category)',
  'CREATE INDEX IF NOT EXISTS idx_vt_tag ON video_tag(tag_name)',
  'CREATE INDEX IF NOT EXISTS idx_actresses_name ON actresses(name)',
  'CREATE INDEX IF NOT EXISTS idx_moyi_v_pubdate ON videos(vod_pubdate)',
  'CREATE INDEX IF NOT EXISTS idx_moyi_vc_vod ON video_category(vod_id)',
  'CREATE INDEX IF NOT EXISTS idx_moyi_v_play_from ON videos(vod_play_from)',
];

/// 给内部工作库补索引（2026-11-23 v58 验机：全球丽影库读
/// videos 太慢——合并库的 videos 表除主键外一个索引都没有，34 万行
/// 全表扫；补索引必须对工作库生效，不能只修主库）。
///
/// 只 CREATE INDEX，不改任何一行数据；表/列不存在、库只读、磁盘满时
/// 单条跳过，整体永不抛错。调用方在只读打开前顺手调一次即可
/// （unawaited，不堵首屏；建过一次后 IF NOT EXISTS 直接跳过）。
/// 返回建成的条数（0 也正常：已经建过、或这个库不是视频库结构）。
Future<int> ensureVideoDbIndexes(String filePath) async {
  Database? db;
  try {
    final file = File(filePath);
    if (!await file.exists()) return 0;
    db = await openDatabase(filePath, singleInstance: false);
    var built = 0;
    for (final sql in _videoDbIndexSql) {
      try {
        await db.execute(sql);
        built++;
      } catch (_) {
        // 表/列不存在（不是视频库结构）或库只读：跳过这条。
      }
    }
    return built;
  } catch (_) {
    return 0;
  } finally {
    try {
      await db?.close();
    } catch (_) {}
  }
}

/// 名单汇总表签名版本：v3 起作品数按同名去重
/// （COUNT(DISTINCT vod_id)），与名单回退现算同一口径；
/// v2 是按 cate_id 求和，同名多行会重复计。
const actressRollupSignatureVersion = 'v3';

/// 已自愈过的文件戳（路径 → 大小|修改毫秒）：同一文件没变
/// 就不再开写连接探一遍。进程内缓存，换库文件戳必变。
final _fastPathStampByPath = <String, String>{};

/// 正在自愈的单飞表（同路径并发开库只跑一份）。
final _fastPathInFlight = <String, Future<bool>>{};

String _fileStamp(File file) {
  try {
    final stat = file.statSync();
    return '${stat.size}|${stat.modified.millisecondsSinceEpoch}';
  } catch (_) {
    return '';
  }
}

/// 女优名单快路自愈（2026-12-15 女优库加载超时定根）：
/// 在线包/导入包本身不带 actress_rollup 汇总表，壳此前也
/// 从没在激活或开库时建过（ensureVideoDbIndexes 与
/// rebuildRollup 都没有生产调用方），名单每次都走回退现算
/// ——对 81 万行 video_actress 做 COUNT(DISTINCT) 全量聚合，
/// 还与总览/轮播/分类等重查询并发抢同一份库，真机冷盘超
/// 过名单 20 秒超时整页报「加载超时」。数据库内容本身没坏
/// （真库实测计数完整），是壳没建快路。
///
/// 本函数在激活后与开库前调用：补齐索引 + 建/刷新汇总表
/// （签名对得上就跳过重建），之后名单查询走汇总表
/// （真库实测 900ms → 4ms）。永不抛错：建不上（只读/磁盘
/// 满/结构不符）回 false，读侧照旧走回退现算，不挡看库。
/// 同路径单飞 + 文件戳缓存，重复开库不重复探。
Future<bool> ensureActressDbFastPaths(String filePath) {
  final file = File(filePath);
  if (!file.existsSync() || file.lengthSync() == 0) {
    return Future.value(false);
  }
  final stamp = _fileStamp(file);
  if (stamp.isNotEmpty && _fastPathStampByPath[filePath] == stamp) {
    return Future.value(true);
  }
  final running = _fastPathInFlight[filePath];
  if (running != null) return running;
  final future = () async {
    Database? db;
    try {
      db = await openDatabase(filePath, singleInstance: false);
      final ok = await ensureActressDbFastPathsOnDb(db);
      if (ok) {
        // 建表改了文件戳：记建完后的戳，下次开库直接跳过。
        _fastPathStampByPath[filePath] = _fileStamp(file);
      }
      return ok;
    } catch (_) {
      return false;
    } finally {
      try {
        await db?.close();
      } catch (_) {}
      _fastPathInFlight.remove(filePath);
    }
  }();
  _fastPathInFlight[filePath] = future;
  return future;
}

/// [ensureActressDbFastPaths] 的核心（连接由调用方给，测试
/// 可注入 FFI 连接）：结构不符（缺 actresses/videos/
/// video_actress 任一）回 false 不写；汇总表签名对得上只
/// 补索引；对不上整表重建（临时表建好再换名，读侧要么见
/// 旧表要么见新表）。重建一条 INSERT…SELECT 完成，不逐行
/// 搬运进 Dart。
Future<bool> ensureActressDbFastPathsOnDb(Database db) async {
  try {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final names = {for (final row in tables) row['name'].toString()};
    if (!names.contains('actresses') ||
        !names.contains('videos') ||
        !names.contains('video_actress')) {
      return false;
    }
    // 索引先补（单条失败跳过：表/列不存在的形态各异）。
    for (final sql in const [
      ..._videoDbIndexSql,
      'CREATE INDEX IF NOT EXISTS idx_videos_category '
          'ON videos(category)',
      'CREATE INDEX IF NOT EXISTS idx_actresses_name_cate '
          'ON actresses(name, cate_id)',
    ]) {
      try {
        await db.execute(sql);
      } catch (_) {}
    }
    final counts = await db.rawQuery(
      'SELECT (SELECT COUNT(*) FROM actresses) AS a, '
      '(SELECT COUNT(*) FROM video_actress) AS v',
    );
    final aCount = (counts.first['a'] as num?)?.toInt() ?? 0;
    final vCount = (counts.first['v'] as num?)?.toInt() ?? 0;
    final signature = '$actressRollupSignatureVersion:$aCount/$vCount';
    await db.execute(
      'CREATE TABLE IF NOT EXISTS actress_rollup ('
      'name TEXT PRIMARY KEY, '
      'first_rowid INTEGER NOT NULL, '
      "avatar TEXT NOT NULL DEFAULT '', "
      'works INTEGER NOT NULL DEFAULT 0, '
      "sex TEXT NOT NULL DEFAULT '', "
      "last_date TEXT NOT NULL DEFAULT '')",
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS actress_rollup_meta ('
      'key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    final meta = await db.rawQuery(
      "SELECT value FROM actress_rollup_meta WHERE key = 'signature' "
      'LIMIT 1',
    );
    final current = meta.isEmpty
        ? ''
        : (meta.first['value']?.toString() ?? '');
    final rollupRows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM actress_rollup',
    );
    final rollupCount =
        (rollupRows.first['c'] as num?)?.toInt() ?? 0;
    if (current == signature && rollupCount > 0) {
      await _ensureRollupWorksIndex(db);
      return true;
    }
    // 形态探针：sex 列 / vod_pubdate 列 / actresses 是否
    // WITHOUT ROWID（瘦身库没有 rowid，first_rowid 占位 0，
    // 读侧按名字映射回填人物 id）。
    final actressCols = await db.rawQuery('PRAGMA table_info(actresses)');
    final hasSex = actressCols.any(
      (r) => (r['name']?.toString() ?? '') == 'sex',
    );
    final videoCols = await db.rawQuery('PRAGMA table_info(videos)');
    final hasPubdate = videoCols.any(
      (r) => (r['name']?.toString() ?? '') == 'vod_pubdate',
    );
    var withoutRowid = false;
    try {
      final ddlRows = await db.rawQuery(
        "SELECT sql FROM sqlite_master "
        "WHERE type = 'table' AND name = 'actresses'",
      );
      final ddl = ddlRows.isEmpty
          ? ''
          : (ddlRows.first['sql']?.toString() ?? '');
      withoutRowid = ddl.toUpperCase().contains('WITHOUT ROWID');
    } catch (_) {}
    final firstRowid = withoutRowid ? '0' : 'MIN(a.rowid)';
    final sexExpr = hasSex
        ? "CASE WHEN SUM(CASE WHEN a.sex = 'male' THEN 1 ELSE 0 END) > 0 "
              "THEN 'male' ELSE '' END"
        : "''";
    final dateExpr = hasPubdate
        ? "COALESCE(MAX(v.vod_pubdate), '')"
        : "''";
    final dateJoin = hasPubdate
        ? 'LEFT JOIN videos v ON v.vod_id = va.vod_id '
        : '';
    await db.transaction((txn) async {
      await txn.execute('DROP TABLE IF EXISTS actress_rollup_new');
      await txn.execute(
        'CREATE TABLE actress_rollup_new ('
        'name TEXT PRIMARY KEY, '
        'first_rowid INTEGER NOT NULL, '
        "avatar TEXT NOT NULL DEFAULT '', "
        'works INTEGER NOT NULL DEFAULT 0, '
        "sex TEXT NOT NULL DEFAULT '', "
        "last_date TEXT NOT NULL DEFAULT '')",
      );
      await txn.execute(
        'INSERT INTO actress_rollup_new '
        '(name, first_rowid, avatar, works, sex, last_date) '
        'SELECT a.name, $firstRowid, '
        "COALESCE(MAX(CASE WHEN a.avatar LIKE '%://%/%' "
        "AND a.avatar NOT LIKE '%/' THEN a.avatar END), ''), "
        'COUNT(DISTINCT va.vod_id), '
        '$sexExpr, '
        '$dateExpr '
        'FROM actresses a '
        'LEFT JOIN video_actress va ON va.cate_id = a.cate_id '
        '$dateJoin'
        "WHERE a.name IS NOT NULL AND a.name <> '' "
        'GROUP BY a.name',
      );
      await txn.execute('DROP TABLE IF EXISTS actress_rollup');
      await txn.execute(
        'ALTER TABLE actress_rollup_new RENAME TO actress_rollup',
      );
      await txn.execute(
        'INSERT OR REPLACE INTO actress_rollup_meta (key, value) '
        'VALUES (?, ?)',
        ['signature', signature],
      );
    });
    await _ensureRollupWorksIndex(db);
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> _ensureRollupWorksIndex(Database db) async {
  try {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_actress_rollup_works '
      'ON actress_rollup(works DESC, name ASC)',
    );
  } catch (_) {}
}
