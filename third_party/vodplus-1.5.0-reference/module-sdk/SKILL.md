---
name: vodplus-module-dev
description: 为影视＋手机版创建、构建和调试 VPM 扩展模块。适用于模块页面、内容源、桌面入口和原生引擎接入。
---

# 影视＋扩展模块开发

交付物是用户可以从「设置 → 扩展模块」安装的签名 `.vpm`。导出包内的 `starter/` 是可独立构建的便签模块，`sdk/` 提供公开接口源码、编译契约和打包工具。

## 从可运行的模块开始

1. 直接使用 `starter/`，或把它复制为与 `sdk/` 并列的模块目录。修改清单里的 ID、名称、简介和开发者。示例入口是 `org.example.notes.NotesModule`，只有重命名 Java 类或包时才同步修改 `entry`。网站可省略。
2. 在 `src/main/java/` 实现功能。页面通过 `PageHost` 获取控件、发起后台请求和导航。将账号、接口请求和界面分别放在相应的类中。
3. 在模块目录使用 JDK 17、Android SDK 36 构建。设置 `ANDROID_HOME` 或在本地 `local.properties` 中指定 `sdk.dir`。

```sh
java -classpath ../sdk/dist/wrapper/gradle-wrapper.jar org.gradle.wrapper.GradleWrapperMain bundleReleaseVpm --no-daemon
```

4. 示例产物为 `build/outputs/modules/vodplus-notes-any.vpm`。从手机文件管理器分享给「安装扩展模块」，对照构建输出核对发布者指纹。在「扩展模块 → 随手记右侧三点 → 桌面入口」点「添加到桌面」并确认。点桌面图标写入便签，保存、退出，再打开检查内容。

产物统一命名为 `vodplus-{模块名}-{架构}.vpm`。独立示例首次构建会生成模块目录下的 `.keys/`。作者自行保管，后续发布沿用同一对密钥并递增 `versionCode`。交付源码或 VPM 时排除私钥。

## 选择接入点

- **页面与桌面入口**。实现 `PageProvider.create`。在清单设置 `desktopRoute` 后，用户可将这条路由固定到桌面。账号管理等短面板使用 `settingsAsSheet()` 和 `compactSheets`。点播首页可实现 `VodHomeActions` 对接宿主的筛选与回顶按钮。见[页面与导航](references/pages.md)。
- **内容源与原生库**。爬虫通过 `CrawlerEngine` 匹配配置。原生包按目标 ABI 产出，随包资源和入口写入签名清单。见[运行时协议](references/protocol.md)。
- **VPN**。权限和前台服务通过宿主提供的 `PageHost.vpn()` 接入。见[VPN 接口](references/vpn.md)。

## 在手机上与 Agent 协作

Operit 可在技能管理中选择「从 ZIP 导入」，选中导出的 `vodplus-module-dev.zip`。其他能读文件的 Agent 可以打开解压后的 `SKILL.md`。在可写工作区中放置同级的模块目录和 `sdk/`，让 Agent 编辑模块工程。[Operit 技能管理](https://github.com/AAswordman/Operit/blob/main/app/src/main/java/com/ai/assistance/operit/ui/features/packages/screens/SkillConfigScreen.kt)

能够执行 Java 和 Android 构建工具的环境可以直接构建。ARM 手机本机构建还需要能在该设备运行的 AAPT2，可在构建参数中用 `-Pandroid.aapt2FromMavenOverride=/实际路径/aapt2` 指定。也可以在手机完成编辑，把模块工程和 SDK 一起交给已配置好的电脑构建，再把 VPM 发回手机安装。
