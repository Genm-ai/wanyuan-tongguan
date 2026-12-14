import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actress_fav_store.dart';
import 'builtin_site_modules.dart';
import 'digg_store.dart';
import 'encrypted_hive.dart';
import 'follow_store.dart';
import 'library_store.dart';
import 'public_folder.dart';
import 'shelf_store.dart';
import 'site_library.dart';
import 'source_registry.dart';

/// 一键全量备份 / 恢复（2026-12-14 鸿蒙群群友反馈：重装不用重装插件）。
///
/// 单个 zip 文件，内容：
/// - `manifest.json`：格式、时间、各类计数（不含任何凭证）；
/// - `prefs.json`：SharedPreferences 全量（设置、站点登记表
///   `juhe_custom_sources`、插件市场已装账 `fxp_market_installed_v1`、
///   idj 索引、enc 插件、海阔/直播订阅账等都在 prefs 里）；
/// - `hive/<box>.json`：历史/收藏类 Hive 箱的**逻辑**导出。箱文件本身
///   用每安装随机密钥加密（EncryptedHive），重装后密钥不在、原文件
///   打不开，所以必须逻辑导出、恢复时写回新箱；
/// - `files/support/…`、`files/docs/…`：插件与站点落盘文件树
///   （见 [_supportDirs] / [_docsDirs]），恢复后不用重装插件。
///
/// 鉴权红线：鉴权凭证/绑定状态（`tg_auth_*`）与一切凭证类 prefs 键
/// （token/secret/password/cookie/session/api_key/网盘凭证等，
/// 见 [isSensitivePrefsKey]）**不进备份，恢复也不覆盖**——备份里
/// 就算被人塞进这类键，恢复时也跳过。本机现有鉴权原样保留。
///
/// 不进备份：女优库大库（有自己的导出）、下载/离线缓存、图片与
/// 章节缓存、日志、随包可重抽的站点库代码缓存（site_library/code）。
class AppBackupService {
  AppBackupService({
    Future<Directory> Function()? supportDir,
    Future<Directory> Function()? docsDir,
    Future<SharedPreferences> Function()? prefs,
    Future<Map<String, Box<dynamic>>> Function()? hiveBoxes,
    Future<void> Function()? onRestoredReload,
    Future<String> Function()? publicRoot,
  }) : _supportDir = supportDir ?? getApplicationSupportDirectory,
       _docsDir = docsDir ?? getApplicationDocumentsDirectory,
       _prefs = prefs ?? SharedPreferences.getInstance,
       _hiveBoxes = hiveBoxes,
       _onRestoredReload = onRestoredReload,
       _publicRoot = publicRoot ?? PublicFolder.publicRoot;

  final Future<Directory> Function() _supportDir;
  final Future<Directory> Function() _docsDir;
  final Future<SharedPreferences> Function() _prefs;
  final Future<Map<String, Box<dynamic>>> Function()? _hiveBoxes;
  final Future<void> Function()? _onRestoredReload;
  final Future<String> Function() _publicRoot;

  static const format = 'hongmeng.app-backup';
  static const version = 1;

  /// support 目录下要备份的子目录（插件/站点落盘处，逐个摸过）：
  /// - site_library：站点库（plugin_site_library.sql(.gz) /
  ///   site_library.db；code/ 是按哈希抽出的代码缓存，可重抽不带）
  /// - site_modules：站点模块（一站一个 json）
  /// - fxp_plugins：市场 jar 插件载荷
  /// - imported_py/js/xbpq/html/legado：用户导入的站源文件
  /// - idj：idj 插件运行态 storage
  /// - backend / core_market：书源核心与核心市场落盘
  static const _supportDirs = [
    'site_library',
    'site_modules',
    'fxp_plugins',
    'imported_py',
    'imported_js',
    'imported_xbpq',
    'imported_html',
    'imported_legado',
    'idj',
    'backend',
    'core_market',
  ];

  /// docs 目录下要备份的子目录：
  /// - plugins：WASM 书源插件；idj_plugins：idj 插件包；
  ///   haikuo：海阔规则 programs.json（下载/分享子目录不带）。
  static const _docsDirs = ['plugins', 'idj_plugins', 'haikuo'];

  /// 历史/收藏类 Hive 箱（逻辑导出）。缓存箱（章节/首页/排行/
  /// 下载/m3u）不带。
  static const hiveBoxNames = [
    'shelf',
    'history',
    'watched_episodes',
    'read_time',
    'actress_favs',
    'digg',
    'follow_stats',
    'watch_stats',
    'reader_underlines_v1',
    'hongguo_account_favorites',
    'hongguo_account_history',
    'hongguo_account_reservations',
  ];

  /// 凭证/鉴权类 prefs 键判定：备份不收、恢复不写。
  /// 按 `_` 分段匹配，避免误伤 author 之类正常键。
  static bool isSensitivePrefsKey(String key) {
    final lower = key.toLowerCase();
    if (lower.startsWith('tg_auth_') ||
        lower.startsWith('cloud_cred_') ||
        lower.contains('api_key') ||
        lower.contains('apikey') ||
        lower.contains('obfs_key') ||
        lower.contains('private_key')) {
      return true;
    }
    const sensitiveSegments = {
      'auth',
      'token',
      'secret',
      'password',
      'passwd',
      'cookie',
      'session',
      'credential',
      'credentials',
    };
    return lower.split(RegExp(r'[^a-z0-9]+')).any(sensitiveSegments.contains);
  }

  /// 不进备份的非凭证键：市场缓存（可重拉、体积大）与站点库
  /// 随包抽取戳（恢复后让装载链自己复核，不拿旧戳挡新库）。
  static bool _isSkippedPrefsKey(String key) =>
      key == 'fxp_market_cache_v1' ||
      key == 'site_library_stripped_purge_v1' ||
      key == 'site_library_bundled_asset_sha256_v1' ||
      key == 'site_library_bundled_direct_sha256_v1';

  static const _supportToken = '{{APP_SUPPORT}}';
  static const _docsToken = '{{APP_DOCS}}';

  String _portable(String value, Directory support, Directory docs) {
    var out = value;
    // 长路径先换，防 docs 是 support 前缀时换错。
    final pairs = [(support.path, _supportToken), (docs.path, _docsToken)]
      ..sort((a, b) => b.$1.length.compareTo(a.$1.length));
    for (final (path, token) in pairs) {
      if (path.isNotEmpty) out = out.replaceAll(path, token);
    }
    return out;
  }

  String _localize(String value, Directory support, Directory docs) => value
      .replaceAll(_supportToken, support.path)
      .replaceAll(_docsToken, docs.path);

  Future<Map<String, Box<dynamic>>> _openHiveBoxes() async {
    final injected = _hiveBoxes;
    if (injected != null) return injected();
    final boxes = <String, Box<dynamic>>{};
    for (final name in hiveBoxNames) {
      try {
        boxes[name] = await EncryptedHive.openBox<dynamic>(Hive, name);
      } catch (_) {
        // 单箱打不开（密钥/降级态）不拖垮整份备份，计数里如实少。
      }
    }
    return boxes;
  }

  static Object? _jsonable(Object? value) => switch (value) {
    null || bool() || num() || String() => value,
    List() => [for (final e in value) _jsonable(e)],
    Map() => {for (final e in value.entries) '${e.key}': _jsonable(e.value)},
    _ => '$value',
  };

  /// 打包备份到单个 zip 文件。优先写手机 Download 目录
  /// （重装不丢、文件管理器可见），写不进去回落应用文档目录
  /// `backups/`，调用方再走系统分享。返回文件与计数。
  Future<AppBackupResult> createBackup() async {
    final support = await _supportDir();
    final docs = await _docsDir();
    final prefs = await _prefs();

    // prefs（滤凭证 + 路径可移植化）
    final prefsJson = <String, dynamic>{};
    var skippedSensitive = 0;
    for (final key in prefs.getKeys()) {
      if (isSensitivePrefsKey(key)) {
        skippedSensitive++;
        continue;
      }
      if (_isSkippedPrefsKey(key)) continue;
      final value = prefs.get(key);
      prefsJson[key] = switch (value) {
        String v => {'t': 's', 'v': _portable(v, support, docs)},
        int v => {'t': 'i', 'v': v},
        double v => {'t': 'd', 'v': v},
        bool v => {'t': 'b', 'v': v},
        List<String> v => {
          't': 'ls',
          'v': [for (final e in v) _portable(e, support, docs)],
        },
        _ => null,
      };
      if (prefsJson[key] == null) prefsJson.remove(key);
    }

    // Hive 逻辑导出
    final boxes = await _openHiveBoxes();
    final hiveJson = <String, String>{};
    var hiveRecords = 0;
    for (final entry in boxes.entries) {
      final rows = <String, dynamic>{};
      for (final key in entry.value.keys) {
        rows['$key'] = _jsonable(entry.value.get(key));
      }
      hiveRecords += rows.length;
      hiveJson[entry.key] = jsonEncode(rows);
    }

    // 文件树清单
    final files = <({File file, String arcName})>[];
    var fileBytes = 0;
    Future<void> collect(
      Directory root,
      String arcRoot,
      List<String> dirs,
    ) async {
      for (final dirName in dirs) {
        final dir = Directory(p.join(root.path, dirName));
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final rel = p.relative(entity.path, from: root.path);
          if (_isSkippedFile(rel)) continue;
          files.add((
            file: entity,
            arcName: '$arcRoot/${rel.replaceAll('\\', '/')}',
          ));
          fileBytes += await entity.length();
        }
      }
    }

    await collect(support, 'files/support', _supportDirs);
    await collect(docs, 'files/docs', _docsDirs);

    final createdAt = DateTime.now();
    final manifest = {
      'format': format,
      'version': version,
      'createdAt': createdAt.millisecondsSinceEpoch,
      'prefsKeys': prefsJson.length,
      'skippedSensitiveKeys': skippedSensitive,
      'hiveBoxes': hiveJson.keys.toList(),
      'hiveRecords': hiveRecords,
      'files': files.length,
      'fileBytes': fileBytes,
      'note': '鉴权凭证/绑定与账号凭证不进备份，恢复不覆盖本机鉴权。',
    };

    final name = 'hongmeng-backup-${_stamp(createdAt)}.zip';
    final target = await _backupTarget(name, docs);
    final encoder = ZipFileEncoder()..create(target.path);
    try {
      void addJson(String arcName, String text) {
        final bytes = utf8.encode(text);
        encoder.addArchiveFile(ArchiveFile(arcName, bytes.length, bytes));
      }

      addJson('manifest.json', jsonEncode(manifest));
      addJson('prefs.json', jsonEncode(prefsJson));
      for (final entry in hiveJson.entries) {
        addJson('hive/${entry.key}.json', entry.value);
      }
      for (final item in files) {
        final rewritten = await _rewrittenText(item.file, support, docs);
        if (rewritten != null) {
          encoder.addArchiveFile(
            ArchiveFile(item.arcName, rewritten.length, rewritten),
          );
        } else {
          await encoder.addFile(item.file, item.arcName);
        }
      }
    } finally {
      await encoder.close();
    }
    return AppBackupResult(
      file: target,
      prefsKeys: prefsJson.length,
      hiveRecords: hiveRecords,
      files: files.length,
      bytes: await target.length(),
    );
  }

  Future<File> _backupTarget(String name, Directory docs) async {
    try {
      final root = await _publicRoot();
      final dir = Directory(p.join(root, 'Download'));
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, name));
      // 先探写：无全部文件访问时 create 可能成功、写才失败。
      await file.writeAsBytes(const [], flush: true);
      return file;
    } catch (_) {
      final dir = Directory(p.join(docs.path, 'backups'));
      await dir.create(recursive: true);
      return File(p.join(dir.path, name));
    }
  }

  bool _isSkippedFile(String rel) {
    final normalized = rel.replaceAll('\\', '/');
    final base = p.basename(normalized);
    if (base.endsWith('.tmp') ||
        base.endsWith('.bak') ||
        base.startsWith('inbox_') ||
        base.startsWith('.staging-')) {
      return true;
    }
    // 站点库代码缓存可按哈希重抽；海阔下载/分享不是规则本体。
    if (normalized.startsWith('site_library/code/')) return true;
    if (normalized.startsWith('haikuo/fileSelect/')) return true;
    return false;
  }

  static const _textExtensions = {
    '.json',
    '.txt',
    '.py',
    '.js',
    '.xbpq',
    '.html',
    '.xml',
    '.m3u',
    '.m3u8',
  };

  /// 文本文件里的本机绝对路径换成占位符再入包（换机/重装路径
  /// 变了也能对上）；二进制（jar/db/sql.gz）原样流式入包。
  Future<List<int>?> _rewrittenText(
    File file,
    Directory support,
    Directory docs,
  ) async {
    if (!_textExtensions.contains(p.extension(file.path).toLowerCase())) {
      return null;
    }
    if (await file.length() > 8 * 1024 * 1024) return null;
    try {
      final text = await file.readAsString();
      final portable = _portable(text, support, docs);
      return portable == text ? null : utf8.encode(portable);
    } catch (_) {
      return null;
    }
  }

  /// 读备份清单（恢复前预览）。不是本格式直接抛 FormatException。
  Future<AppBackupManifest> readManifest(File file) async {
    final archive = await _decode(file);
    final entry = archive.findFile('manifest.json');
    if (entry == null) {
      throw const FormatException('不是万源同观备份文件（缺清单）');
    }
    final decoded = jsonDecode(utf8.decode(entry.content));
    if (decoded is! Map ||
        decoded['format'] != format ||
        decoded['version'] != version) {
      throw const FormatException('不是受支持的备份文件，请用本应用导出的备份恢复');
    }
    return AppBackupManifest(
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (decoded['createdAt'] as num?)?.toInt() ?? 0,
      ),
      prefsKeys: (decoded['prefsKeys'] as num?)?.toInt() ?? 0,
      hiveRecords: (decoded['hiveRecords'] as num?)?.toInt() ?? 0,
      files: (decoded['files'] as num?)?.toInt() ?? 0,
    );
  }

  Future<Archive> _decode(File file) async {
    try {
      return ZipDecoder().decodeStream(InputFileStream(file.path));
    } catch (_) {
      throw const FormatException('备份文件读不了，可能已损坏，请重新导出');
    }
  }

  /// 一键恢复：文件树 → prefs → Hive，鉴权/凭证键一律不写，
  /// 本机现有鉴权绑定原样保留。恢复后重载各存储当场生效。
  Future<AppBackupResult> restoreBackup(File file) async {
    final manifest = await readManifest(file);
    final archive = await _decode(file);
    final support = await _supportDir();
    final docs = await _docsDir();
    final prefs = await _prefs();

    // 1) 文件树：只许写回白名单目录，路径穿越一律拒。
    var restoredFiles = 0;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final name = entry.name.replaceAll('\\', '/');
      final (root, dirs) = switch (name) {
        _ when name.startsWith('files/support/') => (support, _supportDirs),
        _ when name.startsWith('files/docs/') => (docs, _docsDirs),
        _ => (null, const <String>[]),
      };
      if (root == null) continue;
      final rel = name.substring(name.indexOf('/', 6) + 1);
      final segments = rel.split('/');
      if (segments.any((s) => s.isEmpty || s == '.' || s == '..') ||
          !dirs.contains(segments.first) ||
          _isSkippedFile(rel)) {
        continue;
      }
      final target = File(p.joinAll([root.path, ...segments]));
      await target.parent.create(recursive: true);
      if (_textExtensions.contains(p.extension(rel).toLowerCase()) &&
          entry.size <= 8 * 1024 * 1024) {
        try {
          final text = utf8.decode(entry.content);
          await target.writeAsString(
            _localize(text, support, docs),
            flush: true,
          );
        } catch (_) {
          await _writeEntry(entry, target);
        }
      } else {
        await _writeEntry(entry, target);
      }
      restoredFiles++;
    }

    // 2) prefs：凭证/鉴权键跳过（备份里塞了也不写），其余覆盖；
    //    备份没有的键不动（本机鉴权、账号凭证都在这一类）。
    var restoredPrefs = 0;
    final prefsEntry = archive.findFile('prefs.json');
    if (prefsEntry != null) {
      final decoded = jsonDecode(utf8.decode(prefsEntry.content));
      if (decoded is Map) {
        for (final e in decoded.entries) {
          final key = '${e.key}';
          if (isSensitivePrefsKey(key) || _isSkippedPrefsKey(key)) continue;
          final row = e.value;
          if (row is! Map) continue;
          final value = row['v'];
          final ok = switch (row['t']) {
            's' when value is String => await prefs.setString(
              key,
              _localize(value, support, docs),
            ),
            'i' when value is num => await prefs.setInt(key, value.toInt()),
            'd' when value is num => await prefs.setDouble(
              key,
              value.toDouble(),
            ),
            'b' when value is bool => await prefs.setBool(key, value),
            'ls' when value is List => await prefs.setStringList(key, [
              for (final item in value) _localize('$item', support, docs),
            ]),
            _ => false,
          };
          if (ok) restoredPrefs++;
        }
      }
    }

    // 3) Hive：整箱替换为备份状态（收藏/历史往返一致）。
    var restoredRecords = 0;
    final boxes = await _openHiveBoxes();
    for (final entry in archive.files) {
      final name = entry.name.replaceAll('\\', '/');
      if (!name.startsWith('hive/') || !name.endsWith('.json')) continue;
      final boxName = name.substring(5, name.length - 5);
      final box = boxes[boxName];
      if (box == null || !hiveBoxNames.contains(boxName)) continue;
      final decoded = jsonDecode(utf8.decode(entry.content));
      if (decoded is! Map) continue;
      await box.clear();
      await box.putAll({for (final e in decoded.entries) '${e.key}': e.value});
      restoredRecords += decoded.length;
    }

    // 4) 各存储重载生效。
    await prefs.reload();
    final reload = _onRestoredReload;
    if (reload != null) {
      await reload();
    } else {
      await _reloadStores();
    }

    return AppBackupResult(
      file: file,
      prefsKeys: restoredPrefs,
      hiveRecords: restoredRecords,
      files: restoredFiles,
      bytes: await file.length(),
      createdAt: manifest.createdAt,
    );
  }

  Future<void> _writeEntry(ArchiveFile entry, File target) async {
    final out = OutputFileStream(target.path);
    try {
      entry.writeContent(out);
    } finally {
      await out.close();
    }
  }

  Future<void> _reloadStores() async {
    Future<void> guard(Future<void> Function() action) async {
      try {
        await action();
      } catch (_) {}
    }

    await guard(() => ShelfStore.instance.init());
    await guard(() => LibraryStore.instance.init());
    await guard(() => ActressFavStore.instance.init());
    await guard(() => FollowStore.instance.init());
    await guard(() => DiggStore.instance.init());
    // 站点模块表按恢复后的文件重扫；站点库强制重装；
    // 登记表重读 prefs（自定义站/已装账）后对账，插件不用重装。
    await guard(() => BuiltinSiteModules.load());
    await guard(() => SiteLibraryService.instance.load(force: true));
    await guard(() => SourceRegistry.instance.reloadFromPrefs());
  }

  static String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }
}

class AppBackupManifest {
  const AppBackupManifest({
    required this.createdAt,
    required this.prefsKeys,
    required this.hiveRecords,
    required this.files,
  });

  final DateTime createdAt;
  final int prefsKeys;
  final int hiveRecords;
  final int files;
}

class AppBackupResult {
  const AppBackupResult({
    required this.file,
    required this.prefsKeys,
    required this.hiveRecords,
    required this.files,
    required this.bytes,
    this.createdAt,
  });

  final File file;
  final int prefsKeys;
  final int hiveRecords;
  final int files;
  final int bytes;
  final DateTime? createdAt;

  String get sizeLabel {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }
}
