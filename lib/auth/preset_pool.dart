import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:pointycastle/export.dart' as pc;

/// 预置 30 万鉴权 ID 加密池（2026-12-16 用户令：云构建注入不行就拿
/// 鉴权仓库 30 万 ID 加密预内置，机器人下载自动注册绑 TG 号随机抽
/// 同一池 ID，壳用抽中 ID 解密解锁）。
///
/// 资产 assets/auth/preset_pool.bin 只存 ID 的 SHA-256 哈希（排序二
/// 进制），整池 AES-256-GCM 加密预置进包；明文 ID 不进包，抽中 ID
/// 由机器人私发本人，壳算哈希解密池二分比对，命中才解锁。格式：
/// magic HSP1 + count u32le + exp u64le + nonce12 + 密文 + tag16。
/// 生成脚本 tools/tg_auth_worker/gen_preset_asset.mjs 同口径。
const kPresetPoolAsset = 'assets/auth/preset_pool.bin';

Uint8List _poolKey() => Uint8List.fromList(
    sha256.convert(utf8.encode('hongmeng-preset-pool-v1')).bytes);

/// 解密预置池并二分查哈希；命中回 exp（秒），不命中/坏包回 null。
int? presetPoolLookup(Uint8List blob, String hashHex) {
  try {
    if (blob.length < 4 + 4 + 8 + 12 + 16) return null;
    if (ascii.decode(blob.sublist(0, 4)) != 'HSP1') return null;
    final bd = ByteData.sublistView(blob);
    final count = bd.getUint32(4, Endian.little);
    final exp = bd.getUint64(8, Endian.little);
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        false,
        pc.AEADParameters(
          pc.KeyParameter(_poolKey()),
          128,
          blob.sublist(16, 28),
          Uint8List(0),
        ),
      );
    final plain = cipher.process(blob.sublist(28));
    if (plain.length != count * 32) return null;
    final target = Uint8List.fromList([
      for (var i = 0; i < hashHex.length; i += 2)
        int.parse(hashHex.substring(i, i + 2), radix: 16),
    ]);
    if (target.length != 32) return null;
    var lo = 0;
    var hi = count - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      var cmp = 0;
      for (var i = 0; i < 32; i++) {
        cmp = plain[mid * 32 + i].compareTo(target[i]);
        if (cmp != 0) break;
      }
      if (cmp == 0) return exp;
      if (cmp < 0) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return null;
  } catch (_) {
    return null;
  }
}

Uint8List? _cachedBlob;

/// 读预置加密池资产查 ID 哈希（缓存密文，解密每次走内存）。
Future<int?> presetPoolExpForHash(String hashHex) async {
  try {
    _cachedBlob ??=
        (await rootBundle.load(kPresetPoolAsset)).buffer.asUint8List();
    return presetPoolLookup(_cachedBlob!, hashHex);
  } catch (_) {
    return null;
  }
}
