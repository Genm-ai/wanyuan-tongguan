# 模块运行时协议

开发模块时在清单中填写 SDK 提供的接口版本。

## 包格式

文件名使用 `vodplus-{模块名}-{架构}.vpm`，例如 `vodplus-emby-any.vpm` 或 `vodplus-gecko-arm64-v8a.vpm`。架构可选 `any`、`arm64-v8a`、`armeabi-v7a`、`x86` 或 `x86_64`。版本和模块身份记录在签名清单中。

```text
manifest.json
signer.pub
signature.sig
classes.dex
classes2.dex                     # 按需生成
assets/                         # 模块自己的资源
lib/arm64-v8a/                   # 本包对应的原生库
org/example/resources/...       # Java 类路径资源
```

原生包不要求 DEX。代码模块必须有入口和 DEX。打包工具将模块 AAR 及 implementation 依赖转换为 DEX；compileOnly 的 SDK、宿主接口不会重复打入。Java 类路径资源随包保存，避免脚本运行时缺少属性文件。

清单示例：

```json
{
  "id": "org.example.emby",
  "name": "Emby",
  "description": "连接 Emby 服务器，浏览媒体库并继续观看。",
  "developer": "示例开发者",
  "desktopRoute": "home",
  "compactSheets": ["settings"],
  "version": "1.0.0",
  "versionCode": 1,
  "sdk": 6,
  "minSdk": 26,
  "abi": "any",
  "kind": "engine,ui",
  "entry": "org.example.emby.EmbyModule",
  "files": {
    "classes.dex": "由打包工具生成的 SHA-256"
  }
}
```

`versionCode` 为正整数，发布更新时递增。`sdk` 声明模块所需的宿主接口版本，当前兼容 SDK 3 至 7。`kind` 可组合 `engine`、`ui`、`vpn`、`native` 和 SDK 6 的 `browser`。例如，`native,ui` 包同时携带模型设置页 DEX 与当前架构的原生依赖，`browser,ui` 包提供浏览器会话和自己的设置面板。`files` 由打包工具生成。

## 安装与更新

管理弹窗显示签名清单中的 `description`、`developer` 和 `website`。只有模块有可确认的公开项目主页时才填写 `website`，缺省时整行隐藏。

有独立页面的模块可声明 `desktopRoute`。用户从管理弹窗点「桌面入口 → 添加到桌面」并在系统桌面确认后，点击图标会调用 `PageProvider.create(desktopRoute, "")`。桌面入口与底栏、点播的显示偏好独立。原生库无需声明页面入口。

`compactSheets` 列出由内容决定高度的底部面板路由。将长列表放在可滚动容器里，标题和底部操作可固定在列表两端。

可选字段 `icon` 设置模块卡片和桌面图标。例如填写 `"icon": "assets/module-icon.png"`，将 PNG 放在 `src/main/assets/module-icon.png`。本地图标随 VPM 签名。HTTP(S) 图片由宿主加载，缺图时使用应用图标。底栏矢量图标由 `ModuleTab` 提供。

原生包的 `nativeDependencies` 由工具解析 ELF 生成，记录包内动态依赖，宿主按顺序加载；工具同时验证 ELF 的真实架构。除 Android 系统库外，缺失依赖将中止打包。原生配套资产通过 `nativeAssets` 显式列出，例如 MiTV 的 `libmitv.so`；它们和 JNI 一同签名、安装，不再复制到宿主 APK assets 根目录。

安装先检查 SDK、最低系统版本、当前进程 ABI、清单签名及逐文件 SHA-256。拒绝路径越界、重复 ZIP 条目、未签名文件及不完整包。压缩包上限 512 MiB，解包后上限 1 GiB。

RSA 签名覆盖完整清单，清单覆盖所有有效载荷。第一次安装展示发布者公钥指纹。同 ID 更新沿用该密钥，版本不得倒退。如需迁移发布者，`publisherTransition` 必须包含已安装发布者的公钥和该密钥对模块 ID、新发布者指纹的签名。宿主依次验证包签名、迁移凭证和已安装发布者身份，再切换版本。

安装新的纯 DEX 版本时，宿主先结束旧引擎和页面会话，完成更新后以新类加载器载入新包。已创建的媒体播放器和原生库无法安全卸载，含 native 的模块及 Gecko 浏览器更新需要完整退出并重新打开 App。停用模块会移除后续内容请求与导航入口；卸载保留模块数据。内置模块允许停用。

内置包放到宿主 `app/src/main/modules/`。构建只选择当前手机版 ABI 和 `any`，生成 APK 内的摘要索引；同 ID 的候选包发生歧义时构建失败。该目录中没有的包不会自动从模块源码构建或自动下载。

## 入口与引擎

`ModuleEntry.attach(environment)` 只执行一次，可以保存环境、初始化账号存储、注册已有内容实例。不要在 attach 中访问网络或创建界面。

- `normalizeConfig(content, sourceUrl)`：能处理则返回宿主配置 JSON；不接管返回 null。
- `supports(request)`：仅做快速判断，不发起网络请求。
- `create(request)`：返回 CatVod Spider；可以复用既有 Python、阅读或媒体接口实现。同后缀引擎可在这里读取内容后返回 null，宿主继续交给后续模块或内置加载器；不要在 `supports` 中下载脚本。
- `release(key)`、`clear()`：释放对应实例和缓存。
- `proxy()`：需要本地流代理的引擎按协议提供实现。

宿主只负责分发。没有模块接管时继续原有配置和爬虫处理流程，不为缺失引擎新增识别、安装或错误弹窗。

## 媒体库播放进度（SDK 7）

媒体库模块在 `playerContent` 结果内返回不含认证信息的 `modulePlayback` 字符串，以及可选的断点 `position`（毫秒）。模块站源实际被手机播放器选用时，宿主调用 `CrawlerEngine.playback(instanceId, itemId, reference)` 绑定本次结果。这里的 itemId 是播放列表中的单集标识。未实现时默认返回 null。

播放器首次进入播放状态发送 START，播放期间约每 10 秒及暂停、恢复、明显跳转时发送 PROGRESS，切集、结束或退出发送 STOP。仅解析地址、预取、下载与无痕播放不产生上报。回调在主线程执行，模块应自行将网络写入有序移交给后台，并核对账号归属。模块销毁时释放上报队列。

## 存储与边界

类加载器共享 Android、SDK、Spider 和声明的宿主公共库；模块实现和私有依赖优先从自己的包加载。Java 类路径资源也优先取模块自身版本。公开接口尽量使用 Android/JDK 类型，避免把宿主内部类或资源 ID 固化进插件。

`environment.context()` 的文件、缓存及 SharedPreferences 按模块隔离命名；`assetsDirectory()`、`nativeDirectory()` 为本次激活包的数据位置。界面用 `PageHost.context()`，这样才能继承宿主主题。

模块运行在宿主进程，是受信任的代码扩展，不是安全沙箱。宿主校验完整性和发布者，但无法阻止已安装模块主动调用 Android API，也无法隔离 JNI 崩溃。模块开发者应取消后台任务、释放 View 和媒体对象，不能持有已销毁 Activity。安装来源和签名应由使用者确认。

当前协议不建立模块间依赖图。依赖放入自己的 implementation，宿主共享的 SDK/库使用 compileOnly；原生引擎应把配套的 so 放在同一 ABI 包中，避免依赖另一个模块的私有文件。
