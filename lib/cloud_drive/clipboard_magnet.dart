/// 离线页剪贴板磁力自动填充的判定单元（2026-12-12 用户令：
/// 自动检测手机剪贴板自动填充，点一键离线自动清除输入框）。
///
/// 只做判定与已处理签名存取，不碰界面：页面进页读剪贴板后
/// 调 [clipboardMagnetFill] 决定填不填；填过/提交过的签名记
/// 进 [ClipboardMagnetHandled]，剪贴板还是同一批磁力时不再
/// 反复自动填（填完清掉、退出重进都不会马上又填回来），
/// 剪贴板内容变了（签名不同）才再填。
library;

import 'package:shared_preferences/shared_preferences.dart';

import 'magnet_offline.dart';

/// 一批离线链接的已处理签名：磁力按 btih、ED2K 按文件哈希
/// （无哈希按整链）
/// 小写排序拼接——同一批磁力换顺序、换 dn 参数签名不变，
/// 多一条少一条签名就变。
String magnetLinksSignature(List<String> links) {
  final keys = <String>{
    for (final link in links)
      RegExp(
            r'xt=urn:btih:([A-Za-z0-9]+)',
            caseSensitive: false,
          ).firstMatch(link)?.group(1)?.toLowerCase() ??
          (ed2kHashOf(link).isNotEmpty
              ? 'ed2k:${ed2kHashOf(link)}'
              : link.trim().toLowerCase()),
  }.toList()..sort();
  return keys.join(',');
}

/// 剪贴板自动填充判定：该填时回要填的链接与本批签名，
/// 不该填回 null。口径：
/// - 剪贴板为空/无磁力：不填、不打扰；
/// - 输入框已有内容（用户手输/已填未交）：不覆盖；
/// - 本批签名已处理过（填过或提交过）：不重复填。
({List<String> links, String signature})? clipboardMagnetFill({
  required String? clipboardText,
  required String currentInput,
  required String? handledSignature,
}) {
  if (clipboardText == null || clipboardText.trim().isEmpty) return null;
  if (currentInput.trim().isNotEmpty) return null;
  final links = extractOfflineLinks(clipboardText);
  if (links.isEmpty) return null;
  final signature = magnetLinksSignature(links);
  if (signature.isEmpty || signature == handledSignature) return null;
  return (links: links, signature: signature);
}

/// 已处理剪贴板磁力签名的本地存取（SharedPreferences 只记
/// 最近一批签名）：115 离线页与 PikPak 离线弹窗共用同一份，
/// 一处填过/交过，另一处也不再自动填同一批。读不到/记不上
/// 一律静默（当没处理过），绝不因它挡填充或提交。
class ClipboardMagnetHandled {
  ClipboardMagnetHandled._();

  static const prefsKey = 'offline_clipboard_handled_magnet_sig';

  static Future<String?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(prefsKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> record(String signature) async {
    if (signature.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, signature);
    } catch (_) {}
  }

  /// 把一批链接记为已处理（提交成功后调）。
  static Future<void> recordLinks(List<String> links) =>
      record(magnetLinksSignature(links));
}
