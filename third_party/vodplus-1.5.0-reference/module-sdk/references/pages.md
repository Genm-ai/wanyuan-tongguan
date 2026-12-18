# 页面与导航

模块返回普通 Android View。首页、完整设置页和底部面板共用 `ModulePage` 生命周期，模块不用注册 Activity。

```java
public final class ExampleModule implements ModuleEntry, PageProvider {
    @Override
    public void attach(ModuleEnvironment environment) {
        // 保存模块环境，页面出现后再请求数据。
    }

    @Override
    public PageProvider pages() {
        return this;
    }

    @Override
    public ModulePage create(String route, String instanceId) {
        return route.equals("settings") ? new SettingsPage() : new LibraryPage();
    }

    @Override
    public List<ModuleTab> tabs() {
        return Collections.singletonList(new ModuleTab(
                "home", "Emby", "home", "M4,3L21,12L4,21Z"));
    }
}
```

`ModuleTab.id` 在模块内保持稳定，图标是 24×24 坐标中的 Android Path。不要使用系统资源整数作为插件图标 ID。图标颜色、点击态由宿主导航统一设置。

声明 Tab 只表示能力，**不会自动打开底栏入口**。用户点击模块卡片右侧“管理”，在宿主的公共管理弹窗里开启“底栏入口”。该弹窗同时显示模块信息及启用、停用等操作。未声明 Tab 的模块不显示底栏开关。多个入口超过底栏可用位置时，剩余入口出现在“扩展模块”菜单中，仍打开各自独立页面。

点击卡片本身直接进入模块声明的 `settingsRoute()`。`settingsAsSheet()` 返回 true 时使用底部面板，返回 false 时使用二级设置页面，呈现方式由模块决定。Emby 的账号设置使用底部面板。未提供页面的模块会提示没有独立设置，公共操作仍从右侧“管理”进入。

## 页面生命周期

点播站源首页可以同时实现 `VodHomeActions`。用户点右下角的筛选按钮会调用 `showFilters()`，点回到顶部会调用 `scrollToTop()`。由模块显示筛选条件并向自己的数据源查询，宿主负责按钮和可折叠工具栏。

短设置面板可在清单的 `compactSheets` 中填写路由名，例如 `["settings"]`。标题使用 `ModuleUi.panelTitle()`，底部文字操作使用 `ModuleUi.textButton()`。

- `createView(host, state)` 在主线程创建内容，只做轻量 UI 工作。
- `onVisible()` / `onHidden()` 对应 Tab 显隐和前后台变化。
- `saveState(bundle)` 保存滚动或筛选信息；不要把密码、访问令牌放入 Bundle。
- `onBack()` 返回 true 表示页面已经处理返回；否则宿主退出二级页、面板或返回点播。
- `destroy()` 释放监听、WebView、播放器、适配器持有的数据。

数据请求使用 `host.request()`；回调在主线程执行，页面销毁后丢弃回调并取消挂起任务。页面有多个切换请求时仍应使用序号丢弃旧结果，Emby `LibraryPage` 给出了参考。

## 宿主能力

`host.widgets()`：模块可直接取得宿主的文字、分类按钮、图标、搜索框、半透明底板和媒体卡片。颜色与背景由宿主资源及当前主题决定，不要在模块中复制一套主题色。`MediaCard` 的图像、标题底板与进度沿用点播页布局，模块只传入数据和尺寸。

| 调用 | 用途 |
| --- | --- |
| `host.openPage(route, instanceId)` | 模块自己的二级设置或浏览页面 |
| `host.openSheet(route, instanceId)` | 附着当前界面的底部面板 |
| `host.openDetail(sourceKey, id, title, poster)` | 宿主详情页、播放页和观看历史 |
| `host.play(url, title)` | 直接链接播放 |
| `host.image(url, imageView)` | 复用宿主图片加载与缓存 |
| `host.style(view)` | 给异步创建的控件应用当前主题 |
| `host.launch(intent, callback)` | 系统文件选择器等外部页面，返回结果绑定当前模块页面 |
| `host.vpn()` | 申请系统 VPN 授权，启动、停止本模块 VPN 会话 |
| `host.permissions(names, callback)` | 由用户授权系统权限，页面销毁后不再回调 |
| `host.dialog()` / `host.choose()` | 复用宿主弹窗样式 |
| `ModuleUi` | 可选的原生输入框、按钮和布局辅助 |

系统权限仍受宿主 Manifest 限制；文件管理模块可以通过系统目录选择器取得用户授权的目录。外部页面的回调只在当前模块页面存活期间派发，进程重建后由模块自己的状态恢复逻辑继续操作。

模块有账号时，为每个账号注册 `ModuleSource`，保持 instanceId 稳定，删除账号时移除对应实例。宿主将其加入站源选择列表；`homeRoute(instanceId)` 非空时，选中该站源便挂载模块首页，保留原站源切换入口。

手机版使用 `PageProvider.supportsSourceDetail()` 声明支持海报详情，管理员在模块管理中选择详情样式，默认使用普通详情。模块继续通过 `host.openDetail(sourceKey, id, title, poster)` 进入，播放列表、收藏和续播使用原站源的媒体 ID。

海报页读取同一次 `detailContent` 中的 `vod_name`、`vod_pic`、`vod_content`、`vod_year`、`type_name`、`vod_director` 与 `vod_actor`。影片对象允许附带可选的 `vod_artwork` 对象，字段为 `originalTitle`、`rating`（0–10）、`backdrop`、`logo` 和 `cast`（含 `name`、`role`、`image` 的数组）。图片字段填写可直接加载的完整 URL。没有横幅时沿用海报布局，没有评分、Logo 或演职人员时省略对应区域。所有元数据由模块提供。

支持两种入口的模块应实现 `PageProvider.supportsVodPlacement()`。底栏入口显示独立页面，点播站源显示该模块已注册的账号。在 `PageHost.isVodHome()` 为 true 时，宿主已经提供站源切换和搜索栏，页面直接呈现对应账号的内容。
