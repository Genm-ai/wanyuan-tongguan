import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class StorePluginEntry {
  const StorePluginEntry({
    required this.id,
    required this.name,
    required this.author,
    required this.version,
    required this.description,
    required this.apiVersion,
    required this.tier,
    required this.capabilities,
    required this.httpHosts,
    required this.signedRequestHosts,
    required this.downloadUrl,
    required this.sha256,
    required this.size,
  });

  final String id;
  final String name;
  final String author;
  final String version;
  final String description;
  final String apiVersion;
  final String tier;
  final List<String> capabilities;
  final List<String> httpHosts;
  final List<String> signedRequestHosts;
  final String downloadUrl;
  final String sha256;
  final int size;

  bool get isOfficial => tier == 'official';

  static StorePluginEntry fromJson(Map<String, dynamic> j) {
    final perms = ((j['permissions'] as Map?) ?? const {})
        .cast<String, dynamic>();
    List<String> strList(dynamic v) => v is List
        ? v.map((e) => e.toString()).toList(growable: false)
        : const [];
    return StorePluginEntry(
      id: (j['id'] ?? '').toString(),
      name: (j['name'] ?? '').toString(),
      author: (j['author'] ?? '').toString(),
      version: (j['version'] ?? '').toString(),
      description: (j['description'] ?? '').toString(),
      apiVersion: (j['apiVersion'] ?? '1.0').toString(),
      tier: (j['tier'] ?? 'community').toString(),
      capabilities: strList(j['capabilities']),
      httpHosts: strList(perms['httpHosts']),
      signedRequestHosts: strList(perms['signedRequestHosts']),
      downloadUrl: (j['downloadUrl'] ?? '').toString(),
      sha256: (j['sha256'] ?? '').toString().toLowerCase(),
      size: (j['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class RevokedPluginEntry {
  const RevokedPluginEntry({
    required this.id,
    required this.reason,
    required this.revokedAt,
  });

  final String id;
  final String reason;
  final String revokedAt;

  static RevokedPluginEntry fromJson(Map<String, dynamic> j) =>
      RevokedPluginEntry(
        id: (j['id'] ?? '').toString(),
        reason: (j['reason'] ?? '该插件已被维护者吊销').toString(),
        revokedAt: (j['revokedAt'] ?? '').toString(),
      );
}

class PluginStoreSnapshot {
  const PluginStoreSnapshot({required this.plugins, required this.revoked});

  final List<StorePluginEntry> plugins;
  final List<RevokedPluginEntry> revoked;
}

/// WASM 书源插件商店地址（2026-12-15 用户令：上游安装商店加到
/// 我们仓库、用我们的地址）。上游 ch6vip 已下线在线插件商店
/// （官方插件默认内置+手动导入），商店索引改放我们自己的插件
/// 市场仓 fanren-apk-plugins 的 wasm-plugins/ 目录，与插件市场
/// index.json 同仓不同目录、互不干扰。
const String kPluginStoreBaseUrl =
    'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/wasm-plugins';

/// 商店索引候选（与插件市场同口径：直连 raw → 加速前缀 →
/// jsDelivr 兜底，jsDelivr 对 @main 长缓存只作最后兜底）。
const List<String> kPluginStoreBaseCandidates = <String>[
  kPluginStoreBaseUrl,
  'https://gh-proxy.com/$kPluginStoreBaseUrl',
  'https://gh-proxy.playdreamer.cn/$kPluginStoreBaseUrl',
  'https://gh-proxy.org/$kPluginStoreBaseUrl',
  'https://cdn.jsdelivr.net/gh/hoyittvggfh45/fanren-apk-plugins@main/wasm-plugins',
];

class PluginStoreClient {
  PluginStoreClient({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      _baseCandidates = baseUrl != null
          ? <String>[baseUrl]
          : kPluginStoreBaseCandidates;

  final http.Client _client;
  final List<String> _baseCandidates;

  /// 实际命中的商店基址（相对 downloadUrl 按它解析）。
  String get _baseUrl => _hitBase ?? _baseCandidates.first;
  String? _hitBase;

  Future<PluginStoreSnapshot> fetchSnapshot() async {
    Object? lastError;
    for (final base in _baseCandidates) {
      try {
        final snap = await _fetchSnapshotFrom(base);
        _hitBase = base;
        return snap;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('拉取插件索引失败');
  }

  Future<PluginStoreSnapshot> _fetchSnapshotFrom(String base) async {
    final idxUri = Uri.parse('$base/index.json');
    final idxResp = await _client
        .get(idxUri)
        .timeout(const Duration(seconds: 12));
    if (idxResp.statusCode != 200) {
      throw HttpException('拉取插件索引失败（HTTP ${idxResp.statusCode}）', uri: idxUri);
    }
    final idxDecoded = jsonDecode(utf8.decode(idxResp.bodyBytes));
    if (idxDecoded is! Map || idxDecoded['plugins'] is! List) {
      throw const FormatException('插件索引格式无效');
    }
    final plugins = (idxDecoded['plugins'] as List)
        .whereType<Map>()
        .map((e) => StorePluginEntry.fromJson(e.cast<String, dynamic>()))
        .toList(growable: false);

    List<RevokedPluginEntry> revoked = const [];
    try {
      final revUri = Uri.parse('$base/revoked.json');
      final revResp = await _client
          .get(revUri)
          .timeout(const Duration(seconds: 8));
      if (revResp.statusCode == 200) {
        final revDecoded = jsonDecode(utf8.decode(revResp.bodyBytes));
        if (revDecoded is Map && revDecoded['revoked'] is List) {
          revoked = (revDecoded['revoked'] as List)
              .whereType<Map>()
              .map(
                (e) => RevokedPluginEntry.fromJson(e.cast<String, dynamic>()),
              )
              .toList(growable: false);
        }
      }
    } catch (_) {
      // Non-fatal: keep empty revocation list if revoked.json transiently fails.
    }

    return PluginStoreSnapshot(plugins: plugins, revoked: revoked);
  }

  /// Download plugin ZIP and verify SHA-256 before returning the local file path.
  Future<String> downloadAndVerifyZip(StorePluginEntry entry) async {
    // 索引里 downloadUrl 可写相对路径（我们仓内 packages/…），
    // 按命中的商店基址解析；绝对地址原样用。直连失败换加速前缀。
    final raw = entry.downloadUrl.trim();
    final resolved = raw.startsWith('http://') || raw.startsWith('https://')
        ? raw
        : '$_baseUrl/${raw.replaceFirst(RegExp(r'^/+'), '')}';
    final candidates = <String>[
      resolved,
      if (resolved.startsWith('https://raw.githubusercontent.com/')) ...[
        'https://gh-proxy.com/$resolved',
        'https://gh-proxy.playdreamer.cn/$resolved',
        'https://gh-proxy.org/$resolved',
      ],
    ];
    http.Response? resp;
    Object? lastError;
    for (final url in candidates) {
      try {
        final r = await _client
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 20));
        if (r.statusCode == 200) {
          resp = r;
          break;
        }
        lastError = HttpException(
          '下载插件失败（HTTP ${r.statusCode}）',
          uri: Uri.parse(url),
        );
      } catch (e) {
        lastError = e;
      }
    }
    if (resp == null) throw lastError ?? StateError('下载插件失败');
    final bytes = resp.bodyBytes;
    final actualSha = sha256.convert(bytes).toString().toLowerCase();
    if (entry.sha256.isEmpty || actualSha != entry.sha256) {
      throw StateError('SHA-256 校验失败：期望 ${entry.sha256}，实际 $actualSha，已拒绝安装');
    }
    final tempDir = await getTemporaryDirectory();
    final outFile = File(
      p.join(tempDir.path, '${entry.id}-${entry.version}.zip'),
    );
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile.path;
  }

  static bool isNewerVersion(String remote, String local) {
    List<int> parse(String v) =>
        v.split('.').map((s) => int.tryParse(s) ?? 0).toList(growable: false);
    final r = parse(remote);
    final l = parse(local);
    final len = r.length > l.length ? r.length : l.length;
    for (var i = 0; i < len; i++) {
      final rv = i < r.length ? r[i] : 0;
      final lv = i < l.length ? l[i] : 0;
      if (rv > lv) return true;
      if (rv < lv) return false;
    }
    return false;
  }
}
