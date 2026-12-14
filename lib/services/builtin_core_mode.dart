import 'app_variant.dart';
import 'shell_only.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 内置核心模式（2026-12-09 用户定版「核心切换从市场安装」）：
///
/// - **空壳模式（默认）**：主包只留番茄/红果相关内置站
///   （[keepSiteIds]）＋听读内置源（小说/漫画/听书不动）；
///   其余内置站不显示、不可达。修复站与站点集合走插件市场
///   安装接桥（py/jar/海阔/站点合集装完真进站表）。
/// - **内置核心模式**：从插件市场安装「内置核心」内核包后
///   内置站全开（原内置站集合，含 Dart/Rust 修复站——它们
///   本就在核心代码里，核心包是开关＋站点数据）；卸载核心
///   包即回空壳。已装市场包与用户数据两种模式都不丢。
///
/// 模式状态只认核心包装卸账（prefs 标记），不另设设置开关：
/// 市场装 = 开、市场卸 = 关，切换即时生效（装卸后对账重建
/// 站表，不重启）。
///
/// 例外：测试版界面源要内置（用户 2026-12-14 18:35 令，
/// 2026-12-15 整树覆盖正式版同口径）——内置核心恒开、影视站
/// 恒解锁，源直接显示可用，不走市场安装。正式版鉴权保留：
/// 未鉴权/未签到时入口由鉴权页盖住，源恒开不等于免鉴权。
class BuiltinCoreMode {
  BuiltinCoreMode._();

  /// 核心包已装标记（市场装内核包时置真、卸载置假）。
  static const installedKey = 'builtin_core_installed_v1';

  /// 空壳模式保留的内置站：番茄短剧、红果、红果镜像。
  static const keepSiteIds = <String>{'original', 'hongguo', 'hgtvmirror'};

  /// 听读内容类型：空壳模式照常登记（既定口径，听读不动）。
  static const readingContentTypes = <String>{'novel', 'comic', 'audio'};

  /// 模式变更计数：装卸核心包后自增，页面监听它重建站表。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static bool _installed = false;
  static bool _loaded = false;

  /// 测试注入界面判定（真机走编译期 [kHmysUi]）。
  @visibleForTesting
  static bool? debugHmysTestOverride;

  static bool get _hmysTest => debugHmysTestOverride ?? kHmysUi;

  /// 生效的核心已装态：市场装了核心包，或测试版界面源内置恒开。
  /// 空壳版资产不打包，恒不开。
  static bool get _effectiveInstalled =>
      !kShellOnly && (_hmysTest || _installed);

  /// 内置核心是否已装（= 内置站全开）。未装载时按空壳算：
  /// 默认空壳是定版口径，宁可先空后开、不许先全开再摘。
  /// 测试版界面恒开（源要内置，不等装载不等市场）。
  static bool get isCoreInstalled => _effectiveInstalled;

  static bool get isShell => !_effectiveInstalled;

  /// 启动装载（main 里在读站表前 await）。失败按空壳继续。
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _installed = prefs.getBool(installedKey) == true;
    } catch (_) {
      _installed = false;
    }
    _loaded = true;
  }

  static bool get isLoaded => _loaded;

  /// 市场装/卸核心包后调用：落账＋通知。站表对账由调用方
  /// （市场装卸链）随后触发，这里只管模式本身。
  static Future<void> setInstalled(bool value) async {
    _installed = value;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(installedKey, value);
    } catch (_) {}
    revision.value++;
  }

  /// 空壳模式下这个随包内置模块能不能露脸：保留清单内可以，
  /// 其余摘除。非随包模块（市场/外部安装）不走这里判——
  /// 它们不是内置站，两种模式都照常。
  static bool allowsBundledModule(String siteId) =>
      _effectiveInstalled || keepSiteIds.contains(siteId);

  /// 空壳模式下站点库行能不能登记：听读照常；影视/短剧行
  /// 要等核心包或影视站点合集装上（[filmUnlocked]）才登记。
  /// 核心模式全登记。
  static bool allowsLibraryContentType(
    String contentType, {
    required bool filmUnlocked,
  }) {
    if (_effectiveInstalled) return true;
    final type = contentType.trim();
    if (readingContentTypes.contains(type)) return true;
    return filmUnlocked;
  }

  /// 测试注入：直接定模式，不落盘。
  @visibleForTesting
  static void debugSetInstalled(bool value) {
    _installed = value;
    _loaded = true;
    revision.value++;
  }
}
