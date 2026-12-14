/// 鸿蒙影视实验版变体（2026-12-14 用户定版）：
/// `flutter build apk --dart-define=HMYS_TEST=true`（CI 在
/// hongmeng-yingshi 新仓自动带，Gradle 侧 HMYS_TEST=1 同步换
/// 包名 com.hongmeng.yingshi + 应用名「鸿蒙影视」）出实验测试版：
/// - 与正式版鸿蒙视界独立包名可共存；
/// - 先免鉴权：TG 群鉴权/签到门/包名签名自检全休眠不锁，
///   内置源照常装载（与空壳版不同，空壳是摘内置站）；
/// - 底部导航带小说/短剧/影视/漫画/听书/网盘等页签，打开哪个
///   顶部只显哪个区的站点分类；
/// - 测试完等用户通知再添加鉴权（摘掉 define 即回正式口径）。
/// 正式版不带此 define，行为零变化。
const bool kHmysTest = bool.fromEnvironment('HMYS_TEST');

/// 应用显示名：实验版「鸿蒙影视」，正式版「鸿蒙视界」。
const String kAppDisplayName = kHmysTest ? '鸿蒙影视' : '鸿蒙视界';

/// 实验版独立包名（Gradle HMYS_TEST=1 时 applicationId 同步此值）。
const String kHmysPackage = 'com.hongmeng.yingshi';

/// 实验版底栏分区页签 id → 首页分区标签（homeCategories 对位）。
/// 打开哪个底栏页签，首页就锁哪个区，顶部只显该区站点分类，
/// 其他区分类不可见（用户 2026-12-14 定版）。
const Map<String, String> kHmysZoneTabLabels = <String, String>{
  'home': '推荐',
  'novel': '小说',
  'film': '影视',
  'comic': '漫画',
  'listen': '听书',
};
