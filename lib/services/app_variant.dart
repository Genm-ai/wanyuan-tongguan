import 'shell_only.dart';

/// 变体口径（2026-12-15 用户令：测试版整树覆盖鉴权版整树、
/// 保留鉴权）——界面/功能与身份/鉴权拆成两个开关，不再绑死：
///
/// - [kHmysUi]（界面）：测试版全套（分组底栏/分区锁/短剧双入口/
///   全屏流成人+原始/首页无头像行大轮播/源内置恒开）正式版与
///   测试版同开。正式版从此就是测试版整树，只差身份与鉴权。
/// - [kHmysTest]（身份）：仅测试仓构建带
///   `--dart-define=HMYS_TEST=true`（Gradle 侧 HMYS_TEST=1 同步
///   换包名 com.hongmeng.yingshi + 应用名「鸿蒙影视」），免鉴权
///   休眠、与正式版共存。2026-12-15 用户令测试版整树以鉴权版
///   修复过的同版覆盖。导航双版可切换（2026-12-16 用户令
///   鉴权版也要支持切换）：弧形导航底栏三页签（首页/短剧流/
///   我的）+ 长按中间播放圆钮半圆弧转动选其余页签，分组
///   导航首页|多媒体|短剧流|阅读|我的；默认测试版弧形、
///   鉴权版分组，用户切了按用户选的走。正式版不带
///   此 define：包名
///   com.hongmeng.shijie、应用名「鸿蒙视界」不变（覆盖装数据
///   不丢），TG 群鉴权/签到门/包名签名自检全保留照常锁。
/// - 空壳版（SHELL_ONLY）不走测试版界面，口径不变。
const bool kHmysTest = bool.fromEnvironment('HMYS_TEST');

/// 测试版界面/功能开关：正式版与测试版同开，空壳版不开。
const bool kHmysUi = !kShellOnly;

/// 应用显示名：测试版「鸿蒙影视」，正式版「鸿蒙视界」。
const String kAppDisplayName = kHmysTest ? '鸿蒙影视' : '鸿蒙视界';

/// 测试版独立包名（Gradle HMYS_TEST=1 时 applicationId 同步此值）。
const String kHmysPackage = 'com.hongmeng.yingshi';

/// 正式版包名（覆盖装身份不变，数据不丢）。
const String kFormalPackage = 'com.hongmeng.shijie';

/// 分区页签 id → 首页分区标签（homeCategories 对位）。
/// 打开哪个底栏页签，首页就锁哪个区，顶部只显该区站点分类，
/// 其他区分类不可见（用户 2026-12-14 定版，正式版同口径）。
const Map<String, String> kHmysZoneTabLabels = <String, String>{
  'home': '推荐',
  'novel': '小说',
  'film': '影视',
  'comic': '漫画',
  'listen': '听书',
};
