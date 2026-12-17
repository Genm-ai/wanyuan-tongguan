## 2026.12.67（「添加接口」认猫源：js / .js.md5 / .zip 直接装）

### 1. 「添加接口」不再只按 TVBox JSON 解析（用户报「远程 JSON 不是有效的 JSON」）
用户把猫源索引地址 `…/XPTV/main/dist/index.js.md5` 贴进「添加接口」，
被 `addRemoteJson` 的 jsonDecode 打成「远程 JSON 不是有效的 JSON」——
这条通道原来只认 config.json。

- `js_interface_install.dart`：
  - 新增 `installInterfaceAddress`：按地址形态自动分流——
    `.json` → `addRemoteJson` 整批展开；`.js` / `.js.md5` / `.md5` /
    `.zip` / 目录 / 裸域名 → `installJsInterface`（猫源 js，按 `meta.key`
    逐站登记）；认不出扩展名的先按配置试一次，失败再按 js 试。
  - 新增 `installInterfaceLocalFile`：本地选的 JSON / js 源码按内容认，
    js 走 `installJsInterfaceSource` 按站展开（原来本地只吃 JSON）。
  - `installJsInterface` 的后半段（形态分析 + 按站登记）抽成
    `installJsInterfaceSource`，地址版与本地文件版共用同一条链。
  - 新增 `InterfaceImportResult`（站 id 在前、配置容器兜底 + 汇总 + 警告）。
- `site_import_flow.dart`：`_RemoteConfigDialog` 提交改走上面两个入口；
  选文件放开 `json/txt/js/md5`；底部说明重写成「config.json / 猫源 js /
  index.js.md5 / .zip / 本地 JSON 与 js」；成功弹窗带形态与站数、警告逐条列。
  失败原因改走 `_interfaceFailureZh`——`importFailureZh` 对 FormatException
  一律回「文件内容有损坏或编码不对」，会把「接口文件下载失败」「md5 校验
  不通过」这些中文原因吞掉。
- `source_management_page.dart`：站源管理页「添加」的远程配置一路同样走
  `installInterfaceAddress`；下拉项改「远程配置 / 猫源 js」，说明与占位符
  同步；失败提示 `plainAddSourceError` 去掉 `FormatException: ` 英文壳。

### 2. 验证
- 真地址实测（真网络，非 mock）：`…/XPTV/main/dist/index.js.md5` →
  md5 文件 200、js 200（2396378 字节）、md5 校验通过、识别为
  「路由型 js 接口」、按 `meta.key` 拆出 **19 个站**
  （kanav / taiav / rou / madou / avdb / pornhub / kbjfan / ppp / missav /
  jable / qrcode / xvideos / xxxfollow / chigua / hanime / spankbang /
  huangdou / huangguo / heitao）。
  该包 `analyzeJsSpider` 会带一条运行时提醒（内含 `node:crypto` / `cheerio`
  引用），弹窗里如实列出来。
- `flutter analyze lib`：0 error（398 info 全是既有的 material 废弃提示）。
- `js_spider_package_test.dart` 20 条全过，新增 2 条：`.js.md5` 地址走
  「添加接口」装出 2 站且名称用用户填的；本地 js 文件按站展开。

### 3. 出包
- 本地：`build-local-1267.sh` → arm64 release `2026.12.67+20261267`（签名 CN=Hmtomato）。
- 云端：tag `v2026.12.67` 走发布页（签名 CN=Hongmeng Tomato）。

## 2026.12.66（插件市场一键安装后台化 / 书架视频打开即定位播放）

### 1. 插件市场「一键安装」：后台自动装、装完才弹窗
（用户令：「更新插件市场一键安装站点 后台运行自动安装 安装完在弹窗，一键安装要一个图标按钮」）

- `plugin_market_xp.dart`：
  - 页头原来那颗低调的 `download_done` 换成 **⚡ 图标按钮**（key
    `mine-market-install-all`，带底色描边，tooltip「一键安装站点」）。
  - 点击后**不再弹确认框、不再弹进度窗**：直接后台串行装当前筛选下所有
    「可装且未装」的插件；按钮原地变成小转圈 + `已装/总数`
    （key `mine-market-install-all-progress`），页面照常可用。
  - 装完弹 **`MarketBulkInstallResultDialog`**：装好几个、新增几个内置站点、
    没装上的清单（最多列 6 个 + 「等」），有失败时给「重试没装上的」
    （只在那几项上再跑一遍，不重装已装好的）。
  - 人在装的过程中离开这一页也照样装完：`_pendingBulkSummary` 存结果，
    下次进市场 initState 补弹一次，不吞掉。
  - 单个插件的装/卸流程（带进度窗）保持不变。
- 测试 `test/market_bulk_install_dialog_test.dart` 3 条（全成功只有「知道了」、
  有失败列名字且重试 pop(true)、失败清单截断到 6 个）。

### 2. 书架收藏的影视：打开即定位播放
（用户令：「优化书架保存的视频打开不能马上定位播放」）

根因：书架入口只把「上次打开的集号」（`EngineReadingStore.lastIndex`）带进播放页，
秒数要等播放页取完流、`prepare()` 完再 seek 一次——点开先从头放一下才跳回原处，
看着就是没定位。

- `PlaybackResume.shelfEntry`（新，纯函数）：按本地历史（`PlayerHistory`，集 id
  优先、下标兜底）算出「哪一集 + 第几秒」；历史认不出集就退回调用方给的集号且
  不套别集的位置；位置过短（<5s）/越界/看完（剩 <5s）一律不续。
- `drama_site_play.dart`：`openDramaSitePlayback` / `_openDramaSitePlayback` 新增
  `resumeFromHistory`，只由书架入口（`openEngineShelfItem`、书架旧 `adultdrama:`
  收藏）传 true；拿到目录后先算起播点，视频分支把 `startIndex` + `startPosition`
  一起交给 `KernelPlayerPage`——原生在 `prepare()` 前应用，入页第一帧就在上次看到
  的地方，一次开流就够。详情页手点某集、换源另开一页不传这个开关，不会被历史顶掉。
- 取流前就用续播集号（`chapters[resumeIndex]`），老条目也不会白取错一集的流。
- 测试 `test/playback_resume_test.dart` 新增 `shelfEntry` 组 6 条（历史集+秒、
  集 id 优先、老记录按下标、无历史退调用方集号、看完重播、集表变了退兜底）。

### 3. 验证
- `flutter analyze lib`：0 error / 0 warning（398 info，全是既有的 material 废弃提示）。
- 本轮新增 9 条测试全过；`resume_play_memory` / `player_first_frame_history` /
  `library_shelf` / `series_detail_episode_stills` 回归全过。
- `playback_guest_regression_test.dart` 8 条失败：git stash 对照基线一样挂
  （快进步长 10s→5s 后测试仍断言 seek:10），与本次改动无关。

### 4. 出包
- 本地：`build-local-1266.sh` → arm64 release `2026.12.66+20261266`（签名 CN=Hmtomato）。
- 云端：tag `v2026.12.66` 走发布页（签名 CN=Hongmeng Tomato，频道鉴权帖第一行）。

## 2026.12.57（一键检测 / 记忆补齐 / 删导入数据库入口 / 书架再提速）

### 1. 站源管理删「导入数据库」入口
- `source_management_page.dart`：删掉 `_section('import')` 里 key
  `source-management-unified-import` 那行统一导入入口（连 `_startUnifiedImport`、
  `ActressDbImportService` 装配、`sql_text_stream` / `file_selector` 等只为它服务的 import 一并删）。
- 保留：同分组的「源检测」入口、页尾逐文件「导入 Python / Jar / JS / XBPQ」、数据库管理页自己那套导入。

### 2. 站点库弹窗左上角「一键检测」
- `site_detect_batch.dart`（新）：`SiteDetectResults` 按 siteId 记最后一次结果
  （state / 通过步数 / 说明 / 时间），落 SharedPreferences（键 `site_detect_results_v1`），
  重启后「失效」角标与置顶顺序还在；`SiteDetectBatch.run` 后台静默批量扫，
  口径 = 结构 + 可达 + 取样（不扫风险、不试播放，那是源检测页的深检），
  单站 30 秒超时按「无法判定」记（不打失效），并发 4，每站出结果立刻落盘 + revision+1。
- `site_grid_dialog.dart`：标题行最左加按钮（key `site-grid-detect-all`），
  **不弹确认框**、不挡操作，跑起来原地转圈显示 `3/12` 进度；订阅 `revision` 实时重画。
  站卡左上角 `site-grid-detect-dead-<id>` 打「失效」角标（与健康点在两侧，不互盖）。
  排序：先按健康分，最后套检测分档——有效置顶 / 没测过的居中 / 失效沉底，同档保原序。
- `site_detect_report.dart`（新）：跑完从**根导航**弹报告（main.dart 首帧后 bind，
  中途关掉站点库弹窗照样弹得到），列出可用/部分/失效数、失效站逐条说明、
  有效置顶名单，可「清掉失效标记」。
- 测试：`test/site_detect_batch_test.dart` 12 条（记录落盘/读回、失效与可用判定、
  三档排序稳定性、目标映射去重、清失效）。

### 3. 书架/收藏点开再提速
- `drama_detail_cache.dart` 增落盘层：目录按站点+条目写到 `drama_catalog_cache.json`，
  冷启动 `DramaSiteDetailCache.instance.hydrate()`（main.dart 启动链）读回内存，
  点开立刻有目录可开页，上游刷新退到后台；读坏/读不到只按空缓存处理，不挡启动。
- 打开链保持 12.56 的口径：形态能判就不取流、离线直读只对小说。

### 4. 播放/阅读记忆补齐
- 图片浏览（`pics_viewer_page.dart`）：改记 PlaybackResume 口径——按条目记
  `position`（第几张）+ 每章页码，重开续到原图；退出/切图即落盘。
- 听书（`listen_mode_page.dart`）：补上恢复位置与原位置保存两处（此前只记集号）。
- 短剧内嵌（`inline_video_playback.dart` / `player_page`）：进页先恢复原集原秒，
  保存时机与全屏播放器同一套（暂停/切集/完播/退出）。
- 漫画 / 小说 / 影视：沿用 `comic_reader_session`（manga 作用域）、`reader_history`、
  `PlaybackResume`（mdk/mpv/exo 三内核各自内部读同一份历史）。

### 出包
- `build-local-1257.sh` → `app-release.apk`（82.8MB，arm64，release，2026.12.57+20261257）。
- 单测：新加 12 条全绿；`site_library_registry_test.dart` 里两条 `syncSqlSites` 用例
  在 HEAD 12.56 上就红（已 git stash 复核确认与本次改动无关），未动。

## 2026.12.56（源检测搬进壳 / 书架打开提速 / 同步上游 EPUB 结构化块）

### 1. 源检测（照「源检测」0.1.35 的口径搬）
- 规则库：`assets/detect/rules.json`（101 条，v2026-10-15.1，与原工具同版）。
- 判定口径与原工具逐条对齐：
  - 风险分：每条规则只记第一次命中，累加封顶 100；>=80 高危、>=30 中危、其余低危；
    每条发现带行号与当行片段（`source_detect.dart` 顶部有完整说明）。
  - 有效性：结构 → 可达 → 取样 → 播放；能测的步数全过 = 可用，通过 >=2 = 部分，
    <2 = 失效，一步都测不了 = 无法判定。
- 与原工具的分工差异（有意）：那边扫手机里所有 py 文件，这边只测**站源管理里已登记的源**
  （内置/插件/导入/书源），结果直接对应到用户能看见的站。
- 入口：站源管理 → 导入分组 →「源检测」；页内可切全量四步/风险扫描/验播放，
  按状态或风险等级筛选、搜索、导出 JSON 到 `根目录/源检测/`。
- 测试：`test/source_detect_test.dart` 8 条（去重、封顶、分档 80/30、行号片段、真规则库加载 101 条）。

### 2. 书架/收藏打开慢
根因是打开链在 `Navigator.push` **之前**串行等三件网络活，期间界面零反馈：
① 为了「判形态」无脑取一次第一集流；② 每次都现打上游目录；③ 小说才需要的离线直读
（含一次网络状态探测）对所有分区都跑。
改动：
- `drama_site_play.dart`：形态能判出来（书架分区 / 站点登记内容类型 / 站内分型）就不再取流；
  只有全判不出来（老条目、未登记站）才真取一次。
- 新增 `drama_detail_cache.dart`：目录 3 分钟内复用、同键并发合并、失败不缓存，
  反复点开同一本不再重复打上游。
- `library_page_actions.dart`：离线直读只对小说分区跑；打开时立刻在工具栏下出
  「正在打开《书名》」，并挡掉连点。
- 测试：`test/drama_detail_cache_test.dart` 7 条（命中、并发合并、过期、失败不缓存、put、invalidate）。

### 3. 同步上游 `ch6vip/novel-sound`（EPUB 结构化块 · #597）
我们与上游基线对齐在 bf5069e 之前，本次套进 3 个提交：
- bf5069e preformatted code blocks（`<pre>` 保留缩进/空行，等宽渲染）
- 3e67799 tables as scrollable grids（表格不再被压成一行文字）
- 72872ac structured block parsing & search（块解析 + `reader_full_search`）
搬入：`chapter_text_formatter.dart`、`imported_book_store.dart`、`chapter_content_blocks.dart`、
新增 `reader_full_search.dart` / `reader_structured_blocks.dart` / `test/fixtures/structured_blocks.epub`。
本工程自写接线（上游那份混进了 AI 阅读与选择高亮接缝，本工程没有那两个模块）：
- `ReaderContentBlock` 增加 `code` / `table` 与 `isCode` / `isTable` / `isProse`
- 生成循环统一走 `ChapterBlock.readerText`（偏移/朗读/搜索坐标不乱）
- 代码块：等宽字体 + 浅底色（`spec.blockBackground`），测量与渲染的内边距对齐
- 表格：`ReaderTableBlock` 双向滚动；分页模式独占一页、块高 = 页高
- 分页视图：`isProse` 才挂选中标记层，代码块整块当文本画，表格走 `ReaderBlockContent`
验证：上游 5 条结构化块测试全过（1 条「表格内搜索定位/高亮」skip：需先接全文搜索面板 UI），
`chapter_text_formatter_test` 12 条、`chapter_content_test` + `imported_book_store_test` 45 条全过。
未同步（见 `上游同步对照-2026.12.56.md`）：自动朗读移植、设置页重组、章节查找快捷键、
夸克网盘 400 刷新令牌、Hive 键损坏启动恢复、漫画跨章续读。

### 4. 验证与遗留
- `flutter analyze lib`：0 error / 0 warning（391 条 info 为既有 material 弃用提示）。
- 既存失败：`reader_page_test` 4 条与 `reader_experience_test` 1 条（MaterialLocalizations /
  extras 解析），已用 stash 对照改动前基线，结果一致，不是本轮引入。
- 真机未验：检测页对 200+ 站的耗时（全量四步会串行跑网络）、EPUB 表格在真机上的横向滑动手感。


## 2026.12.41（鉴黄师一播就失败：过盾通道在真机上根本是空的 + 书架换站播）

### 根因（这版最重要的发现）
12.40 给带请求头的取页补的「伪装指纹」通道 = `PyBridge.cfFetchSync` →
`py_spider_host.cf_fetch` → `_do_http` → `_do_http_curl` → **`from curl_cffi.requests`**。
但 `android/app/build.gradle.kts` 的 chaquopy pip 清单里**从来没有 curl_cffi**
（Android 也没有 curl_cffi 的 abi 轮子），所以那句 import 每次 ImportError →
静默 return None → 兜底拿回的还是 urllib 那页挑战页。真机上这条通道**一直空转**，
12.40 的改动等于没生效。这就是「改了还是播不了」的原因。

### 实测（沙箱真网络）
- javrate：requests 普通 TLS → 403 + "Just a moment"（5168B）
- curl_cffi（1.2 各种 fingerprints）→ 依然 403（managed challenge，不是纯 TLS 指纹）
- **cloudscraper → 200 / 299211B 真页面**，且它 1.2.71 的 native interpreter 是纯
  python（包里已有 cloudscraper + requests_toolbelt + pyparsing，chaquopy 早装上了）
- 整链实测：首页 200(296KB) → 详情 200(230KB) → 播放页 200(13.6KB) →
  `initialSignedUrl` m3u8 → 新鲜 token 立刻取 200（330B master playlist）
  （m3u8 token 有时效，隔几分钟再拿同一个 token 就是 403 —— 这是过期不是防盗链）

### 改动
1. `py_spider_host.py`：新增 `_do_http_cloudscraper` + `_cs_session`（按 UA 复用会话，
   挑战只解一次，cf_clearance 留着）；`_do_http_disguised` 定为
   **cloudscraper → curl_cffi** 顺序（cloudscraper 才真跑挑战脚本），
   `_do_http` 的降级一律走它。带请求头的 `cf_fetch` 自动受益。
2. `lib/hiker/haikuo_js_prelude.dart`：**无头 `fetch(url)` 原来直连原生
   `__HK_NATIVE.fetch`，一个头都不带** —— 规则的 UA（`__HK_UA`）这条路上丢了，
   且只有它走得到过盾兜底。改成统一走 `__hkRequest`（合上规则 UA，走原生
   requestJson 的「直连 → 过盾」升级链）；`request/get/post` 也补 `__hkGuardBlocked`，
   被盾时抛明确原因而不是把挑战页当内容解析成零条；`$.require` 远程子页同改。
3. `lib/services/drama_site_play.dart`：书架/历史点开时来源站不可用
   （站被下架、规则被删、旧版本存的站 id 不认）不再只弹「该站源当前不可用」，
   改为按标题在还能用的影视站里搜同名（番号一致或标题互相包含才算），
   找到就在那个站播。这段挪到扣费之前，避免换站播重复扣元宝。

### 验证
- `flutter analyze`：0 error / 0 warning（841 全是既有 info）
- `py_spider_host.py`：py_compile 通过；沙箱里用壳内同一份代码跑 cf_fetch 两页均 200、blocked=false
- 包：arm64 82.7MB，签名 CN=Hmtomato `b32c4f7a…a290`（12.29 以来同一把，可覆盖装）
- 包内核过：app.imy 里 pyc 含 `_do_http_cloudscraper`；tdjson/mihomo/tdtg 残留 0
- **真机未验**：Chaquopy 里 cloudscraper 首次解挑战耗时、以及盾站首页/详情是否还在走缓存
# STATUS — 鸿蒙番茄（hmtomato-src）

## 2026.12.47（2026-12-07）
用户实报：**db 数据库挂载后换播放老域名，替换成功但 db 文件没保存新域名；
版本更新或卸载重做、重新挂载又要换一遍。**

### 1. 为什么「显示成功、文件里却没变」
1. 写进的是 WAL：这批 who's 挂载库是 WAL 模式，事务提交后新数据在
   `<库>.db-wal` 里，主库文件还是老内容。只要这份 -wal 没并回去
   （进程被杀、把 .db 单独拷走、重装后只剩主库文件），用户看到的就是
   「又变回老域名」。原来的收尾只有一句 `wal_checkpoint(TRUNCATE)`，
   还包在 catch 里——真机上库被别的连接占着（挂载页正开着同一个库、
   死链检测会话），checkpoint 失败被吞掉，等于没做。
2. 挂载副本：手动选文件那条路是把 .db 拷进
   `应用私有目录/mounted_dbs/` 再登记。换域名改的是副本，源文件
   （MYTV/db 里那份）没动；卸载重装/重新挂载又从源文件拷一份老库回来，
   于是又得重换。
3. 顺带查出一个真 bug：set-based 快路径 `UPDATE ... REPLACE()` 会把
   `老域名:8443` 这种带端口的行改成 `新域名:8443`（定版口径是「老端口
   不保留」），而换完老域名已不在、慢路径也捞不到它了。

### 2. 改动
- `actress_db_link_rewrite.dart`
  - 开写前先把库 `PRAGMA journal_mode=DELETE`（切换失败不打断），
    写完再 checkpoint + 切 DELETE；关库后还核 `<db>-wal`，有内容就
    重开再并（最多 3 次 × 250ms）。
  - 关库后只读数一遍残留；`residualRows > 0` 自动补刀（重开、重扫、
    重写、再落盘、再数），仍不为 0 就如实报，不再只报成功。
  - 快路径加 `NOT LIKE '%老域名:%'`，带端口的行交给慢路整段换。
  - 新增 `fileHasLegacyHost()`（按字节顺序扫文件，不动 SQL）与
    `autoReapplyIfNeeded()`（按戳记判断 + 用记忆的域名自动补换）。
- 新增 `link_swap_memory.dart`：把「上次换成的域名」和「每份库换完的
  戳记（大小+修改时间）」记在应用私有目录 `link_swap_memory.json`，
  覆盖安装后还在；卸载重装会清私有目录，所以同一份 JSON 再镜像到
  `<手机存储>/MYTV/.hmtomato_link_swap.json`（有 MYTV 目录且有全文件
  权限时），重装后从这里接回「上次换成的域名」，重新挂载就自动补换。
- 接线：数据库管理页手动挂载后、一键处理挂载 .db 后、本地数据库页
  挂载后、打开挂载库前，都跑一次自动补换；弹窗默认新域名改成
  「上次换成功那个」；结果区加了「已复核残留 0 条 / 复核没通过」。
- 修掉了这个功能自己的测试假后端（它不支持 set-based 快路径，导致
  `actress_db_link_rewrite_test` 在改动前就有 2 条红的）。

### 3. 验证
- `flutter test test/actress_db_link_rewrite_test.dart`：**24/24 过**
  （含新增 4 条：戳记去重、文件被换回老库自动补换、无记忆不动、
  文件无老域名不开写连接）。
- `flutter analyze` 改动文件：0 error / 0 warning（剩 5 条基线 info）。
- 已知（改动前就有，非本轮引入）：`mounted_library_test` 的
  「分类条＋卡网格出数」在 HEAD 上就红；`actress_local_db_page_test`
  在 HEAD 上就卡在「主库卡显文件名与大小」。
- 真机未验：手机侧点一次「更换」后拔掉/杀掉进程再看文件，以及重装后
  重新挂载是否自动补换——这两条要用户装 12.47 后实测。


## 2026-12-06 · 12.39：tdtg（TG短剧）整套删除
用户令：**删除 tdtg 所有东西**。已删干净的部分：
- `assets/py_sites/tdtg_tg.py`（内置 py 站点源，整个 assets/py_sites 目录）
- `assets/tdtg_pack/`（今天临时加的离线依赖，未进过任何正式包）
- `android/app/src/main/jniLibs/arm64-v8a/libtdjson.so`（37MB）
- `android/app/src/main/jniLibs/arm64-v8a/libmihomo.so`（62MB）
- `pubspec.yaml` 里 `assets/py_sites/`、`assets/tdtg_pack/` 两条声明
- `SourceRegistry` 的 `_ensureBundledPySites()` 注册与落地逻辑
- 新增 `SourceRegistry._purgeLegacyTdtg()`：老版本已经写进持久化的
  `tdtg_tg` 条目一次性摘掉、记墓碑、删掉 imported_py 里那份脚本
- `android/app/build.gradle.kts` 里关于"随包内置 TDLib"的注释

包体积影响：118MB → 预计 ~70MB（-99MB 原生库/资源）。
闪退结论（供以后查）：录屏逐帧看，崩在「正在下载离线包 0%」之后不到 1 秒，
进程级死亡（白屏→桌面）。两个可疑点都在 tdtg 自己的启动链上：运行时把
4 个分包共 55MB base64 读进内存，以及 `subprocess` 拉外部二进制（壳里
fork 会带走整个进程）。功能既然不要了，直接整块拔掉，不再赌哪一处。


## 这版换了底
用户 2026-12-03 令：**凡人修仙版源码做底**，改成「鸿蒙番茄」。
- 底：`fanren-src`（凡人 / fqapp，版本 2026.12.6+20261206）→ 派生 `hmtomato-src`
- 包名 / namespace：`com.hongmeng.fanqie`（与凡人共存安装，中文名不能做 applicationId）
- 应用显示名：**鸿蒙番茄**
- 图标：整套换成鸿蒙那份（mipmap 五档 + adaptive icon，背景色 #11181E）

## 本轮改了什么
1. **弹窗全量 XP 皮**
   - 搬入 `lib/widgets/xp/xp_window_kit.dart`（XP 窗体/标题栏/银按钮/分段进度，纯 UI）
     与 `xp_dialog.dart`（`XpAlertDialog`，参数与 AlertDialog 兼容）
   - 批量替换：34 个文件 / 55 处 `AlertDialog(...)` → `XpAlertDialog(...)`
   - 自绘弹窗另加 `lib/widgets/xp/xp_dialog_shell.dart`：
     `XpDialogShell`（套外壳、内容区底色可指定）+ `XpSimpleDialog`（SimpleDialog 替身）
     已套：选站弹窗、站点宫格、分享看图（两处）、播放器选集/弹幕设置、
     阅读器九宫格设置、首页站点库装载框、设置页两个选择框、云盘/演员库/导入等
     （这些原本内部就是 AlertDialog，上一轮替换已覆盖）
   - **主体 UI 一律没动**（用户明令：凡人界面不变，只换弹窗）

2. **插件市场（放在「我的」里，替掉原凡人插件管理）**
   - 删 `lib/widgets/mine/mine_plugin_section.dart` 与它三个过时 UI 测试
   - 新 `lib/widgets/mine/plugin_market_xp.dart`：XP 观感的市场区
     （搜索 / 分类条 / 卡片（安装·卸载·不支持）/ 已装列表 / XP 安装进度窗）
   - 新 `lib/services/fxp/plugin_market_store.dart`：拉 `fanren-apk-plugins` 索引
     （直连失败走 gh-proxy 加速）、缓存、sha256 校验、按载荷类型落地
   - 搬 `lib/services/fxp/fxp_package.dart`（FXPK/fxp1 格式层，凡人体系同源）
   - **装完真能用**：`kind=pyImport` 的站点行 → `SourceRegistry.addPyImport`
     直接进站点表可播；`.idjplugin` 文本包 → `IdjPluginStore.installBundleText`
   - jar / 直播 / 模块包如实标不支持（本树没有对应消费端，不装假活）
   - 布局坑：市场区不能用 GridView/横向 ListView/TextField（会和「我的」外层
     ListView 抢手势、也破坏既有测试），已改 Wrap + 弹窗搜索

3. **番茄取流**（修，不是搬）
   - `ApiClient.content` 新增 `timeout` 参数，新增 `dramaPlayTimeout = 45s`
     （默认 20s 会把慢成功的番茄取流误判成失败）
   - `PlayerPage` 取流 loader：主线失败（报错/超时/空地址）→ 红果兜底
   - 新 `lib/services/hongguo_fallback.dart`：复用现成 `HongguoContentClient`
     搜索 → 详情 → `fallback-play-info` 取 `main_url`；剧名二元组相似度
     0.62 门槛防串剧，超出可播集数返回 null（不拿别集冒充）

## 验证情况
- `flutter analyze`：0 error（96 条全是历史 info）
- 单测：`mine_page_test`＋`hongguo_fallback_test` 19/19；
  `plugin_market_parse_test`、`plugin_samples_parse_test`（10 个真实包）全过
- 真实数据验证：仓库索引 200 条全部解析；10 个真实 FXPK 包（随机抽样）逐个解析通过，
  都能解出 pyImport 站与 py 源码
- 红果兜底真实链路已验证（2026-12-03 01:38）：
  `/api/search/result?query=闪婚老公` → 200，拿到 series_id；
  `/detail?series_id=…` → 200，拿到 vid_list（5 个 vid，网页端只放前几集）；
  `POST /api/video/protected/fallback-play-info?aid=8662` → 200，返回真实 main_url
  （含 mime_type=video_mp4）。即兜底线本身是活的，不是纸上方案
- ⚠️ 抓到的真 bug 并已修：格式层里 py 站点的 kind 是 **pyImport**，不是 py
  （按 py 判会把站全跳过 = 装完空包）

## 没做 / 没验
- 真机未跑（结论来自静态检查 + 单测 + 真实接口/真实包解析）
- jar 站点包：`addJarImport` 要求 http 地址，包内 jar 需落盘走本地代理，本版未接
- 桌面端 `DesktopLogin` 那个 1000×700 大弹窗没套 XP 壳（Android 主路径不会走到）
- XP 覆盖口径：AlertDialog 全量（55 处）；自绘弹窗覆盖了选站/宫格/看图/播放器选集与
  弹幕/阅读器九宫格/首页装载框/设置选择框这些常用路径
- 演员库整块搬火蚁：huoyi-src 里没有前端演员库模块，无源可搬（此前已说明）

## 签名
`android/hmtomato.jks`（storePass/keyPass: hmtomato2026，alias: hmtomato）
与凡人原版、与旧鸿蒙包都不同 → 装之前先卸载旧版

---

# v2026.12.7（20263207 / versionCode 20261207）

## 本版改动
1. **数据库页宫格列数可切**（`lib/actress/actress_list_page.dart`）：
   工具栏加列数键，2/3/4 列轮换，选择写进 `actress.grid.columns`（SharedPreferences），
   下次进页照上次的列数显示。
2. **数据库导入进度框改 XP 自解压向导样式**（新文件
   `lib/widgets/xp/xp_import_progress_dialog.dart`）：
   蓝色标题栏 + 米色窗体 + 银色按钮，四段式进度（正在导入 → 已处理 N 条语句 →
   预计剩余时间 → 完成/取消），并把 `lib/actress/import_job_service.dart` 的进度回调
   从「每行都刷」改成节流（最多 20 次/秒，各阶段开始/结束必刷），导入大库不再卡界面。
   `lib/actress/actress_db_manage_page.dart` 接这个框（原来只有一行文字）。
3. **首页错误/空态与自动重试**（`lib/pages/home_provider.dart`）：
   拉取失败不再整页空白——本地有旧数据先给旧数据并标「显示的是上次的结果」，
   网络类错误自动重试一次（1.2s 后，最多 2 次），仍失败出「重试」兜底页；
   首页区块类型不认识时逐块过滤，不再整页丢内容。
4. **插件市场（我的页）滚动冲突收尾**（`lib/widgets/mine/plugin_market_xp.dart` +
   `test/mine_page_test.dart`）：分类条与「我的」外层列表抢手势的问题归零，
   测试里 `scrollUntilVisible` 统一指定外层滚动区。

## 验证情况
- `flutter build apk --release` 通过（整包，三 ABI 在一个包里）
- 测试：`mine_page_test` 13/13 全过；`flutter analyze` 无 error（构建通过为准）
- ⚠️ 已有红例（**不是本版引入**，已在无本版改动的情况下复跑确认）：
  `actress_list_no_category_row_test`「名单默认全量／其余入口不变」、
  `actress_db_dual_test` 若干条 —— 都是 12.6 之前就红的历史用例
- 真机未跑

## 产物
- `output/HongmengTomato-2026.12.7-universal.apk`（187.4MB，arm64-v8a + armeabi-v7a + x86_64）
- 包名 `com.hongmeng.fanqie`，应用名「鸿蒙番茄」，versionName 2026.12.7 / code 20261207
- 签名证书 SHA-256 `0e8a2779…1415b`，与上一版不同 → 装之前先卸载旧版

---

# v2026.12.8（20261208 / versionCode 20261208）

## 本版改动（用户四条，逐条对上）

1. **阅读区（小说 / 漫画 / 听书）详情页分流**（`lib/pages/series_detail_page.dart`、
   `lib/services/drama_site_play.dart`）
   - 新增 `SeriesDetailPage.inlineVideoPlayback`（默认 true，影视区行为不变）。
   - `openDramaSiteItem` 对阅读区（`isReadingSite`）传 false：**不再挂影视区那块
     16:9 内联视频播放器**，进页也不自动起播。
   - 根因（本轮定位）：阅读站的「集」是章节，取流回来是 `novel://` 正文 /
     `pics://` 图集 / 音频直链；而 `EpisodeSource.fromResponse` 只认 http/https，
     塞进视频播放器必抛「获取播放地址失败」——用户看到的就是「播放失败 / 点了没反应」。
     关掉内联播放器后，选集与播放钮统一走 `onPlaySelection` →
     `openDramaSitePlayback` → 阅读器 / 看图 / 听书。
2. **播放器分流兜底**（`lib/pages/player_page.dart`）
   - 站源取流（`contentLoader` 非空）时先看响应里的**原始地址**（`_rawPlayUrlOf`，
     绕开只认 http 的 `fromResponse`），不是视频就登记一次改道：
     `novel://` → `ReaderPage`，`pics://` → `PicsViewerPage`，音频直链 →
     `ListenModePage`；`pushReplacement` 顶掉播放页，返回直接回详情页。
   - `_nonVideoRouted` 只改道一次，预取与回退阶梯重复取流不会连环推页。
3. **番茄取流 + 红果兜底**（上一版落地的链，本版保留并跟着回归）
   - 主线 `/api/v1/videos/{id}` 超时/报错/空地址 → `HongguoFallback`
     （搜索 → 详情取 vid → fallback-play-info 取 main_url，剧名相似度 0.62 门槛防串剧）。
   - 已验证红果兜底路径本身是活的（见下「现网探针」）。
4. **插件市场「一键装全部」**（`lib/widgets/mine/plugin_market_xp.dart`）
   - 按当前分类筛选出「可装且未装」，确认弹窗 → XP 进度窗串行装完，
     逐个报第 N/M 个；装完的 pyImport 站直接进站点表。

## 现网探针（本轮实测，Rust 阅读区 38 站）

新增两个探针测试（默认 `#[ignore]`，需要时手动跑）：
- `rust/tests/reading_live_probe.rs`（既有）：31 站 categories/catalog/detail/search
- `rust/tests/reading_e2e_probe.rs`（本轮新增）：一路走到**取流**，核「能不能真读」

取流实测（2026-12-03）：
- 小说：`69story` 正文 14937 字、`buliang` 95575 字、`aabook` 455 章（首章 11271 字）、
  `h528` 12507 字 —— `novel://` 正文真拿到。
- 漫画：`55comics` 8 张、`kmh001` 190 张、`mhbl` 20 张 —— `pics://` 真图真链。
- 听书：`tingyou`、`ximalaya`（2848 集）回真 http 音频流。
- 目录/详情/搜索：ximalaya、shuyinfm、tingyou、hongguo 等听书站全通。

**站方侧异常（不是本版引入，也没在本版"修"）**：
- `1000novel`、`canovel`：本机出口被 Cloudflare 挑战页拦（403 / "Just a moment..."），
  目录取空。手机侧是住宅 IP，可能正常——**本机无法验证，不猜**。
- `ylxs`：分类有、目录 0 条（站方结构或线路问题）。
- `shuyinfm`：分类/目录/详情正常，实测那本书首章「暂无可用的播放线路」（站方数据）。

## 验证情况
- `flutter analyze`：**0 error / 0 warning**（95 条全是历史 info）
- 新增测试 `test/series_detail_reading_split_test.dart` 3/3：
  阅读区详情页无内联播放器、点章节走分流回调；影视区默认仍挂播放器；地址分流判据。
- 回归：`mine_page_test`（13）、`hongguo_fallback_test`、`series_detail_player_pinned_test`
  + 新增用例，共 27/27 全过。
- Rust：`reading_e2e_probe` 实跑通过（真正文 / 真图 / 真音频，见上）。
- **真机未跑**：本机没有设备，结论来自静态检查 + 单测 + 真实上游接口实测。

## 产物
- `output/HongmengTomato-2026.12.8-universal.apk`（三 ABI 合一包）
- 包名 `com.hongmeng.fanqie`，应用名「鸿蒙番茄」，versionName 2026.12.8 / code 20261208
- 签名与 12.7 同一把（`android/hmtomato.jks`）→ 装之前先卸载 12.6 及更早的包

# v2026.12.9(20261209 / versionCode 20261209)
## 本版改动(番茄取流失败 + 红果兜底这条线)
1. **番茄取流门实测到底**(`rust/tests/live_*.rs` 四个探针)
- `/novel/player` 门:POST 与 GET(带/不带 query)四个 host 全回 **200 但 body 0 字节**;
  签名与设备包都对(状态 200 说明是业务层空回,不是签名被拒)。
- 补 4 个现网探针把每一跳的形状打出来,谁断了直接看得见:
  `live_chain_probe`(首页 -> 详情 -> 播放门)、`live_gate_status`(逐门打状态码,
  区分 403/500 与空 200)、`live_door_retry`(同族 GET 与 `video_model/v1` 备选)、
  `live_reading_player`(`/reading` 家族门找还能摸到业务层的门)。
- 播放门冷却/轮换状态机保持不变(`playback_routes.rs`),单测 15/15 过。
2. **红果兜底给出"为什么兜不上"**(`lib/services/hongguo_fallback.dart`)
- 新 `HongguoMiss{none, noSeries, beyondEpisodeRange}`:红果搜不到同剧 vs 有剧但
  只放出前 N 集,两种情况分开登记,不拿预告/别集顶。
3. **播放页失败提示说人话**(`lib/pages/player_page.dart`)
- 番茄主线超时/报错/空地址 -> 红果兜底(12.8 落地),本版把兜底结果接进提示:
  超范围时显示「红果只放出前 N 集,这一集没有」,搜不到时显示「红果没这部剧」。
- 只兜一次(`_hongguoNoticed`),预取与回退阶梯重复取流不会连环推页。
- `hongguoProvenFor(title)`:**6 小时内红果兜上过的剧,下次直接先走红果**,
  省掉番茄那条注定失败的重试与超时(进程内记忆,退出即清)。
## 验证
- `flutter analyze`:0 error / 0 warning(95 条历史 info)
- Rust `cargo check --all-targets` 过;`cargo test --lib playback` 15/15
- Dart:`hongguo_fallback_test` + `playback_fallback_test` 22/22
- **真机未跑**,结论来自静态检查 + 单测 + 现网接口实测
## 产物
- `output/HongmengTomato-2026.12.9-universal.apk`(三 ABI 合一,187.4MB)
- 包名 `com.hongmeng.fanqie`,应用名「鸿蒙番茄」,2026.12.9 / 20261209
- SHA256 `89d9f8269b60ff94f2db1de0bb41c788ce7f8a09d601e5e41235d1a0cb333d96`
- 签名与 12.7/12.8 同一把 -> 装之前先卸载 12.6 及更早的包
## 已知未做
- jar 类插件包本树没有消费端,仍标不支持(不装假活)。
- 番茄 `/novel/player` 空 200 是站方行为,客户端只能走红果兜底,
  没有"破解站方"的第三种解法。

# v2026.12.10(20261210 / versionCode 20261210)
## 本版改动(内置阅读站三类统一走原生版式)
根因:内置源的书点开一律进影视式 `SeriesDetailPage`(选集宫格 + 追剧),
点开再按地址形态分流 —— 听书源给的是 m3u8 或无扩展名直链,按扩展名判不出
音频,被判成视频送进视频内核 → 黑屏。

1. 新 `lib/pages/engine_reading_detail_page.dart`
   - `EngineReadingDetailPage`:书/漫画/听书共用的阅读详情页,版式对齐番茄原生
     (封面 + 标题 + 作者/章节数 + 简介 + 目录 + 主按钮「继续阅读/开始阅读/继续收听」
     + 加入书架 + 换源)。
   - `engineReadingKindOf(siteId)`:按站点注册表 + 核心阅读站表判品类
     ('novel' / 'comic' / 'audio'),影视站回 null 走原来的影视详情。
2. 新 `lib/pages/engine_audio_page.dart`
   - `openEngineAudioPlayback(...)` 把内置听书源接进番茄原生 `AudioPage`
     (Media3 播放、目录、上一首/下一首、定时、倍速、边听边读那套 UI 全复用)。
   - loader 全注入:`sourceLoader`(走 `resolveSource` 的取流缓存 + 站点头代理)、
     `extrasLoader`(空)、`voicesLoader`(原声)、`subtitleLoader` / `timePointLoader`(空)
     → `_offline` 成立,不碰番茄任何接口。
   - `bookId` 用 `engine:<siteId>:<seriesId>`,听书进度/加入书架与书架历史一致。
3. `lib/services/drama_site_play.dart`
   - `openDramaSiteItem`:核心阅读站直接进 `EngineReadingDetailPage`,不再进影视详情。
   - `openDramaSitePlayback`:听书站的集**直接定性成音频**(不再靠扩展名猜),
     走 `AudioPage` 而不是 `ListenModePage`。
   - 新增 `engineAudioSourceOf(...)`:一集 → 可播地址(复用取流缓存与代理头)。
## 验证
- `flutter analyze`:**0 error / 0 warning**(99 条历史 info;本版新增文件 0 info)
- 新增 `test/engine_reading_kind_test.dart` 3/3:品类归类、影视站回 null、地址分流判据
- 回归 `audio_page_test` / `audio_offline_playback_test` / `audio_playback_scope_test` 62/62
- 构建:`flutter build apk --release` 通过(187.5MB)
- **真机未跑**,结论来自静态检查 + 单测;听书源现网取流实测见 v2026.12.8 段
## 产物
- `output/HongmengTomato-2026.12.10-universal.apk`(三 ABI 合一,187.5MB)
- 包名 `com.hongmeng.fanqie`,应用名「鸿蒙番茄」,2026.12.10 / 20261210
- SHA256 `db8a91f766f21bb2e3d6afa29b966d96be0b9fe10a2df6202f3c4451f0c02378`
- 签名与 12.7/12.8/12.9 同一把 → 装之前先卸载 12.6 及更早的包
## 已知未做
- 无扩展名的 HLS 直链靠 ExoPlayer 按 Uri 猜类型(`.m3u8` 能认);遇到纯无扩展名
  的 HLS 源可能判不到 —— 现网听书源返回的都是 mp3/m4a 直链或带 .m3u8,未遇到。

# v2026.12.11（20261211 / versionCode 20261211）

## 本版改动（用户四项：漫画不出图 / 听书获取不到 / 顶部品牌名）

### 1. 漫画「有的站不出图」= 图床防盗链，实测 403
- **55comics**：图床 `img.manhua18h.com` 裸请求必 403（带站点头 206 image/jpeg）。
  `play()` 以前只回 `pics://` 不带 header，Dart 侧就无法把头带给图床 →
  整话空白。现在回 `header: {User-Agent, Referer: https://www.55comics.com/}`。
- **ho5ho**：`hhmg2.b-cdn.net` 同样 403（带 Referer 200，304KB 真图）。同样补头。

### 2. 漫画「有的站取不到图」= 站方改版，解析跟不上
- **dongmanla** 2026-11 把阅读器改成**一页一张图**（`第 1 / 19 页`，翻页
  `/manhua/chapter/{mid}/{cid}/{n}.html`），老的整章 `data-src` 列表没了。
  重写 `chapter_images()`：先判总页数，再每批 8 页并发抓每页 JSON-LD
  `ImageObject.contentUrl`，上限 120 页；单页形态仍走老解析兜底。
  实测：19 页 19 张，首图 200 image/jpeg 112KB。
- **kmh001**：有些章（预告/番外）本页 `images` 就是空数组。新增兜底：
  从同页 `sources`（同一话在别家镜像站的章节页）取最多 3 个镜像页，
  抓正文图（≥3 张才算数），仍拿不到才报错。

### 3. 听书「获取不到 / 一直正在加载」= 本地代理整包缓冲
- `local_media_proxy` 的 `/r/` 通道以前是 `_client.get(...)` **整包读进内存**
  再回第一个字节：几十 MB 的有声书等于让播放器干等，30 秒后直接超时。
- 改为**流式直通**：`send()` → 判 `content-type`/`content-length`（audio/、
  video/ 或 >4MB）→ 直接 `addStream` 边下边回，透传 `Content-Range` /
  `Accept-Ranges` / `Content-Length` / `Content-Encoding`；小包与 HLS 清单
  仍走原来的缓冲+改写+预取逻辑。
- 实测上游：13 个听书站里 12 个能拿到真音频（206、audio/mp4|mpeg|mp4a-latm），
  其中 **bilibili 裸链 403、必须带 Referer** —— 这条一直由 `_proxyIfNeeded`
  带头走代理，现在代理不再整包缓冲。

### 4. 顶部品牌名
- 「凡人修仙观影传」→「鸿蒙番茄」：App 标题、首页品牌行、权限引导文案、
  播放诊断标题，以及对应单测断言（共 10 个文件 14 处）。

## 现网实测（2026-12-03，rust/tests/reading_artifacts_probe.rs，新增产物级探针）
不只看「取流有没有返回地址」，而是把地址真拉下来：
- 漫画 11 站 × 每站 3 章：55comics ✓、ho5ho ✓、dongmanla ✓、kmh001 ✓（202 张）、
  kuaikan ✓、mhbl ✓、modu18 ✓、nnhanman ✓、tencent ✓；
  `csmanhua` 已改成 HLS 视频（返回 m3u8，按视频链路播）；`kxmanhua` 部分书
  章节页 src 全空（站方未下发图，非解析问题）。
- 听书 13 站：tingyou / hsvoice31 / hysxs / ximalaya / tingshuwang / lrts /
  bilibili / yuntu / bookan / asmrmoon / asmrhoney 均 206 真音频；
  hongguo 走核心中继（测试里无本机服务，属预期）；shuyinfm 站方回
  「暂无可用的播放线路」。

## 验证
- `flutter analyze`：0 error / 0 warning（99 条历史 info）
- Rust `cargo test --lib reading`：172 过（新增 dongmanla 翻页、kmh001 镜像解析单测）
- **真机未跑**；两处历史遗留失败测试（moyi_home_preview / moyi_style_zones 的
  「热播推荐」断言）把品牌名改回旧值仍失败，与本版无关。

# v2026.12.14（20261214 / versionCode 20261214）

## 本版改动（用户两项：导入弹窗「无法取消」＋「文件没有从左到右飘」）

### 1. 取消点了没反应
- 根因：`XpImportProgressDialog` 里「取消」与「任务结束自动关窗」共用一个
  `_closing` 标志。点取消先把 `_closing=true`，任务真停时反而判成「已在关」
  不再关窗，窗上数字冻住 → 看起来完全没反应。
- 修：拆成 `_cancelTapped`（用户意图）与 `_popped`（是否已出栈）两个状态；
  点取消立刻把面板文案换成「正在取消，等当前这一批写完就停…」、按钮置灰显示
  「正在取消…」、剩余时间停止倒数；服务落终局后无条件关窗。
- 服务侧：`ActressDbImportService.clearCancel()` 每轮开始前清标志，
  上一轮的取消不会带进新一轮（整批导入时下一份 `start()` 也不会重置成不可停）。

### 2. 搬运示意是静态图，不动
- 根因：画到 `CustomPaint` 里的 `progress` 从来没有人给它变过值，永远是常量。
- 修：加 `AnimationController`（1200ms 循环，`repeat()`），把 0→1 的进度喂给
  自绘的搬运示意 → 小文件真的沿虚线从左往右飞；进度条与文案仍在同一帧里刷新。

### 3. 取消后不要像失败
- 用户自己按取消 / 上次被中断：不再走红字「失败」，改一行普通提示
  「已取消，原数据库没有改动」/「上次导入被中断，原数据库没有改动」。

## 验证（本轮实跑）
- `flutter analyze`：0 error / 0 warning（100 条历史 info，均在 test/ 与旧文件）
- `test/import_cancel_test.dart` 4/4：取消标志立刻为真、批量取消不吃掉、
  clearCancel 生效、进度窗取消有反馈且落终局后自己关窗（含动画帧断言：
  两次不同时刻画笔对象不同 = 真在动）
- `test/actress_db_dual_test.dart` 29/29：双库来源/激活/`.db` 收编/外置导入/
  管理页渲染；`.db` 5 个用例的假件改为带真 SQLite 魔数（2026-12-01 起按内容嗅探）
- 包内核对：aapt2 读到 `versionName='2026.12.14' / versionCode='20261214'`、
  包名 `com.hongmeng.fanqie`、label「鸿蒙番茄」；`lib/arm64-v8a/libapp.so`
  里能查到本版新文案（正在取消…/已取消，原数据库没有改动），确认改动真在包里
- 两处历史遗留失败测试仍在（`actress_activation_preview_test` 要写
  `/home/hatch/workspace/...` 的 PNG，环境里无此路径，`toImage` 挂住超时；
  与本版改动无关）

## 产物
- `output/HongmengTomato-2026.12.14-universal.apk`（三 ABI 合一，187.5MB）
- `output/HongmengTomato-src-2026.12.14.zip`（2681 个文件，118.8MB，剔了
  build/.dart_tool/rust/target/windows ephemeral 符号链接）
- `output/SHA256SUMS-2026.12.14.txt`
  - apk `e986f2c9843adda9b81d33479504f7514250820418608748f8d26facea8995a2`
  - src `ddc181e70b46166b705ec8ce26f46904f19a83f3dc993c3e3c2cb4a3c7382634`
- 签名与前几版同一把 → 覆盖装；12.6 及更早的先卸

## 2026-12-16 两件（用户 12-04 提的）

### 1. 弹窗外那圈「白色透明框」——去干净了
根因两层，都改了：
- **主题给 Dialog 配了半透明描边**（`app_theme.dart` 深/浅两套 `dialogTheme`
  都有 `side: BorderSide(color: line, width: 0.6)`）。XP 弹窗为了窗框自绘，
  `Dialog` 背景是透明、又没传 `shape`，于是继承主题描边 → 在透明底板上画出
  一个大圆角白框（截图那个）。
  → 新增 `XpDialogHost`（`lib/widgets/xp/xp_window_kit.dart`）：把背景/阴影/
    surfaceTint 全透明、`shape` 无描边、`clipBehavior: none` 的 Dialog 外壳，
    `insetPadding` 默认 24。`XpAlertDialog`、`plugin_market_xp` 三处、导入进度
    窗全部换成它。
- **`XpWindowFrame` 外层 `Center` 会撑满父高度**（Dialog 的 Material 被拉到
  接近满屏，底板就成了一个大空框）。改成 `Align(heightFactor: 1)`：高度严格跟
  内容，宽度仍撑满可用宽（受 `maxWidth` 限制）。
- 新增回归测试 `test/xp_dialog_white_frame_test.dart`（4/4）：宿主不吃主题描边、
  窗框高度跟内容、真实弹窗里窗框高度 < 屏高一半、宽度仍撑满。改回旧写法会红（已反向验过）。

### 2. 启动页：图标转起来 + 系统启动图标不显示
- `lib/main.dart` 两处加载页（读盘 / 起服务）合并成 `_BootLoading`：把 App 图标
  （`assets/images/app_logo.webp`）圆裁成圆盘，9 秒一圈匀速旋转，底下原本文案；
  「离线阅读」入口照旧挂在下面。
- Android 系统启动页：`drawable`/`drawable-v21` 的 `launch_background` 从白色 /
  `?colorBackground` 改成新色 `@color/splash_background`（亮 `#EAF1F7` =
  用户截图的底色，夜 `#14132B` = App 深色画布）；新增 `values-v31`、
  `values-night-v31` 的 `LaunchTheme`：`windowSplashScreenAnimatedIcon` 换成
  全透明 `drawable/splash_icon_blank`、背景/图标底色同色 → Android 12+ 不再甩
  那个居中大图标，冷启动从点图标到首帧一个色，不白闪。
- `build-local.sh`：补一段自动找 `python3.11`（系统没有就退回 `uv python install 3.11`
  那份）。本轮构建就是卡在这里，chaquopy 报 "is not a valid Python 3.11 command"。

### 验证
- `flutter analyze lib/main.dart lib/widgets/xp lib/widgets/mine/plugin_market_xp.dart`：No issues
- `mine_page_test` + `xp_dialog_white_frame_test`：17/17 全过
- `flutter build apk --release` 通过（187.5MB）；包内核对
  `versionName='2026.12.16' versionCode='20261216'`、`com.hongmeng.fanqie`、
  label「鸿蒙番茄」、native-code 三 ABI、`libapp.so` 里能查到 `app_logo.webp`
- ⚠️ 真机没跑（环境里没有设备）：白框、启动页旋转、Android 12+ 启动图标隐藏
  这三处都是按代码与单测结论交付，请装上后看一眼

### 产物
- `output/HongmengTomato-2026.12.16-universal.apk`（187.5MB，三 ABI）
  sha256 `977d2031abc2820ee3322a6a147b9f8dbb018e35cf2a2527604cbf1994d6cd9c`
- `output/HongmengTomato-src-2026.12.16.zip`（剔 build/.dart_tool/rust/target/output）
  sha256 `726ada9bb1b4c2b9f38e3a4b9110e74cae9708d45ef5d5739153e40e38de2395`
- `output/SHA256SUMS-2026.12.16.txt`
- 签名证书 SHA-256 `0e8a2779…415b`，与前几版同一把 → 覆盖安装

## 2026.12.20（20261220）—— 内核外置 + 市场换核

**内核拆出去了**：产物、源码、校验、市场索引搬到独立仓库
`hoyittvggfh45/fqapi-core`（tag v2026.12.20）。主仓留 `prebuilt/core/`
一份可用产物，`scripts/stage_core.sh` 可把它铺进 jniLibs（不装 Rust 也能出包）。

**换核走现成的插件市场**（不再单独开设置页）：
- 分类条新增固定分类「内核」，位置：全部插件 → 内核 → 影视 → …
- 当前核心卡：来源（内置/导入）+ 版本 + 待重启标记 + 本机架构
- 版本行：「换用」= 下载 → sha256 → ELF 头 → 架构 → FRB 符号 → content-hash → 落盘
- 底部：本地导入 / 恢复内置（仅导入态）/ 市场源 / 刷新
- 下载直连不通自动换镜像（jsDelivr ↔ GitHub raw）

**启动链**（lib/services/backend_transport.dart）：
- `_defaultRuntimeInit` 先 `prepareForStartup()`；导入核存在则
  `ExternalLibrary.open(导入路径)`，否则 `RustLib.init()`
- 导入核初始化失败 → `rollBackImportedCore()` → 当场用内置核重试一次
- `backend_service` 健康检查通过后 `markStartupHealthy()`；没通过则 journal
  保持 attempting，下次启动自动删导入核并回滚（manager 原有机制）

**Android**：`CoreRestartActivity`（独立进程 `:core_restart`，300ms 杀主进程
→ 300ms 拉回 MainActivity）+ MainActivity `fqapp/core_restart` 通道 +
manifest 注册。前后台交接，不在后台硬 kill。

**验证**：
- `flutter analyze` 全量 0 error / 0 warning（103 info 全为历史风格提示）
- `flutter test`：backend 四件套 + 插件市场 + idj 存储 69/69 全过；
  新增 `test/core_market_parse_test.dart` 11/11（索引解析 / 架构挑包 / 镜像互换）
- 产物：`core/` 三 ABI 经 `verify-core.py` 全 OK（ELF 机器码 + FRB 符号）
- 线上 manifest 两条通道 200（raw + jsDelivr），产物 HEAD content-length 与清单一致
- 包内核对：versionCode 20261220 / 2026.12.20、label 鸿蒙番茄、三 ABI
  libfqapi_core.so 齐、CoreRestartActivity 已注册（:core_restart）、
  新文案（内核/市场源/换用/恢复内置/正在校验/换核没成功）均在 libapp.so
- 签名 SHA-256 `0e8a2779…415b`（与 12.19 同一把，可覆盖安装）
- **真机未验**（换核重启、下载安装整链需真机点一遍）

## 2026-12-31（v2026.12.31）海阔规则 JSON 导入 + 影视区分类弹窗

- 外部打开 / 批量导入的 .json 增加海阔规则判型（LocalJsonKind.hiker / LocalImportKind.jsonHiker）：
  认 find_rule / col_type / hiker:// / class_name+class_url 特征，数组与 {data:[...]} 包裹也认；
  认出来走海阔导入链落账，分区记影视区、站 id 带 hiker: 前缀。修复前一律「JSON 内容无法识别」。
- 影视区分类条：分类 >11 时只排前 9 个，末尾「全部分类 N」弹四列网格；当前选中项必留在横排。
- test/hiker_rule_json_import_test.dart：7 份真规则逐条验解析/分类数/MY_URL/分流，22 条全过。
- 已排除的方向：`sdetail_find_rule: "*"` 是海阔「沿用详情规则」约定，代码里已跳过，不是 bug。

## 2026-12-06 · 一起看 + 逆向 LeeHikeView 运行时吸收

版本：2026.12.32 / versionCode 20261232（本地包证书 b32c4f7a，可覆盖 12.29/12.31 本地包）

### 这轮做了什么
1. 一起看（按 星辰1.4.1 提取出的 MQTT 协议原样复刻，Java → Dart）
   - lib/watch_together/mqtt_ws_client.dart：手写 MQTT 3.1.1 over WebSocket（CONNECT+遗嘱 / SUBSCRIBE QoS1 / PUBLISH QoS1+retain / PUBACK / PINGREQ），WebSocket 带 `mqtt` 子协议。
   - lib/watch_together/watch_room_session.dart：3 个公共 broker 依次重连、clientId=xc+hex、三个主题（msg / p/{client} / state）、在线表 retain、房主 3 秒 sync、客人 1500ms 才校正。
   - lib/pages/watch_room_page.dart：房间页（video_player 播放、房主可拖/客人只读、选集、聊天、弹幕、成员条）。
   - 入口：lib/widgets/watch_together_entry.dart（昵称 / 建房可选密码 / 6 位房号进房）；挂两处：详情页 appbar（核心内容）、影视区站点详情页「加入追剧」下面（用同一 contentLoader 取流）。
   - 未做：实时合唱/K 歌（上游是运行时下载 voice.dex + WebRTC，源码不在提取范围内）。
2. 逆向 LeeHikeView RuleRuntime 吸收（只增不改）
   - assets/hiker_runtime/{Acorn.js,LegacyDeclarations.js} + /__rt/ 白名单路由。
   - 规则代码编译统一走 hkCompile：只有 SyntaxError 才用兼容层改写重试（重复声明 / if 后直接 let / 依赖里 script 级词法声明）。
   - Java 语义补缺：Java.type()、java.util.HashMap、AtomicBoolean、AtomicInteger.compareAndSet、java.lang.Double/Boolean。
   - 没吸收：DOM.js / HTMLParser.js（WebView 自带 DOMParser，pdfa 已走原生 querySelectorAll）、DrpyHiker（Skulpt 跑 python 规则，尚未接）。
3. 影视区分类只出「全部」的修复
   - 根因方向：`categories()` 见到 class_name 非空就直接返回；规则把 class_name 留成一颗「全部」占位时（杏色吧型），真实分类在子页模块首页输出里，永远收不到 → 分类条只剩一颗「全部」。
   - 现在：只有存在真实分类才直接用；只有占位时照旧走模块内分类收割，收不到再退回声明值。
   - 回归：test/hiker_categories_placeholder_test.dart（2 条）。

### 验证
- flutter analyze：新增文件 0 error / 0 warning（余下是仓库既有的 material 弃用 info）。
- flutter test：watch_together_and_runtime_absorb_test（8 条）、hiker_categories_placeholder_test（2 条）全过。
- 包级：com.hongmeng.fanqie · 2026.12.32 / 20261232 · arm64 · 82.59MB · CN=Hmtomato b32c4f7a · V2 有效；assets/hiker_runtime 两份脚本在包内；libapp.so 里 `xc/room/` 在。

### 未验/待办
- 没真机：房间互联、跟播校正、分类收割的真实规则表现都要装上看。
- 分类若仍只有「全部」：需要那条规则的 JSON（站源管理导出）才能定位是收割失败还是规则本身没分类。

## 2026-12-06（v2026.12.36）海阔备份导入修闪退 + tdtg 全内置

### 1. 导入闪退（用户实报「导入闪退」「选不了文件」）
根因两层，都不是玄学：
- **选不了文件**：安卓按扩展名过滤时把扩展名转 MIME，`.db` 在系统 MIME 表里
  没有对应项（`file_selector_android` 里 `tryConvertExtensionsToMimetypes`
  直接丢弃），筛选条件变成 json/txt/zip 三种 → 备份库整片灰掉、点不动。
  → 新增 `pickRawFiles()`（`XTypeGroup` 走 `*/*`，不过滤类型）。
- **导入闪退**：旧路 `pickTextFiles` 先把整份文件 `readAsBytes`（备份包 162MB），
  再 `ZipDecoder().decodeBytes` 一次解开（里面还裹着 data.zip 80MB / rules.zip 62MB），
  再 `db.query` 全表 5183 行、明文 88MB 的规则正文一起进内存 → 必 OOM。
  → 新增 `HaikuoBackupImporter`：
  - 只看文件头判型（SQLite 魔数 / PK），不整包读；
  - 自写 `HikerZipIndex`：读中央目录 → 只把 `hiker_54.db` 一个条目
    512KB 分块 inflate 到临时文件（实测 112,607,232 字节、646ms、
    sha256 与 `unzip` 解出的原件完全一致）；
  - 规则表按 200 行分页读（`LIMIT/OFFSET`），一页解析完就压成压缩态条目；
  - 落库走 `HaikuoStore.mergeJsonEntries`：直接按条目 Map 并库、逐条
    流式写 `programs.json`，不拼上百 MB 的大字符串。
- **运行期内存**：`HaikuoProgram` 的正文（script/raw）落盘改成 gzip+base64
  （`body` 字段，>1KB 才压），读盘时不解压，只有真正要跑这条规则时
  `script`/`rawJson` getter 才解一次（同实例内缓存）。5183 条的整库
  不再明文躺在内存里。
- 导入过程有 XP 进度窗（`HikerImportProgressDialog`，壳自带窗体样式），
  显示「正在解出 hiker_54.db / 正在解析规则 N/M」、右下角可取消
  （已写入的条目保留）。

### 2. tdtg（TG 短剧）全内置
- `jniLibs/arm64-v8a/libtdjson.so`（37.7MB，TDLib 1.8.61）与
  `libmihomo.so`（64MB，mihomo v1.19.34，从包内 mihomo.gz 解出）随包；
  两者的 ELF `p_align` 都是 16384（16KB 页对齐过）。
- `AndroidManifest` 打开 `android:extractNativeLibs="true"`：库要能从
  nativeLibraryDir 按路径访问（dlopen / exec 需要）。
- `assets/py_sites/tdtg_tg.py`：原版 py 打三处补丁——
  1. `_native_lib_dir()/_native_lib()`：走 `Application.getApplicationInfo().nativeLibraryDir`；
  2. `_td_lib_path()` 兜底返回 `libtdjson.so`（随包那份）；
  3. `_mihomo_source()` 把随包 mihomo 列为最高优先候选，`ensure_exe()`
     命中 native 目录时直接执行（应用私有目录 Android 10+ 是 noexec，
     拷过去反而跑不起来）；
  4. 数据目录/设置文件默认落到 `getFilesDir()/tdtg`，不依赖存储权限。
- `SourceRegistry._ensureBundledPySites()`：首次启动把资产 py 写到
  `imported_py/tdtg_tg.py` 并登记成 `tdtg_tg` 站（`extra.builtin=true`，
  影视区「内置导入」位显示「TG短剧」）；删掉后按墓碑不再自动回来。
- 登录：走它自带的 TDLib（手机号 / 验证码 / 两步密码），不需要 telethon
  ——chaquopy 的 pip 装不了 telethon 依赖的 pyaes（只有 sdist），试过会
  直接 `ResolutionImpossible`，别再加回去。

### 3. 详情页「一起看」按钮
用户报「太长占位」：原来单独占一整行（`SizedBox(width: infinity)`）被拉成
一条细长条。改成与「加入追剧」同一行平铺、各占一半、同高 44。

### 验证
- `flutter analyze lib`：0 error。
- `flutter test test/hiker_backup_import_test.dart test/hiker_backup_stream_import_test.dart`：
  7/7（含真备份包解压一致性、正文压缩往返、并库同名替换）。
- 包级：`com.hongmeng.fanqie` · 2026.12.36 / 20261236 · arm64 · 118MB ·
  签名 CN=Hmtomato `b32c4f7a…`（与 12.29–12.34 同一把，可覆盖安装）·
  libtdjson/libmihomo/libfqapi_core 都在、assets/py_sites 在。
- **真机未验**：TG 登录、代理拉起、导入 5000 条规则的实机耗时，都要装上看。

## 2026.12.37（一起看：功能按钮 + 客人看不到画面）

用户报两件事：①房间页播放器下面那排按钮（对比另一版界面）没了；②别人进房间看不见画面。

### 1. 播放器下面补一排功能按钮
`WatchRoomPage` 在播放器下方加了 `_statusStrip()`（连接/跟随/房主进度一行）+ `_actionBar()`：

- 声音（静音切换 `setVolume 0/1`）、全屏（横屏全屏页 `_RoomFullscreenPage`）、
  比例（铺满/完整画面，和画面右上角那颗同一个 `_fillScreen`）、自动（自动连播下一集）、退出房间；
- 客人多一个「跟随房主」（关掉就不再被 seek 校正，自己播；状态条会写明）、
  房主位置换成「选集」；全房都有「弹幕」开关。

### 2. 客人看不见画面 —— 四个原因逐个修掉
1. **丢请求头**：`_onGuestSync` 重起播传的是空 headers，盗链 CDN 直接 403。
   现在 `_onGuestState`/`_onGuestPlay` 把 `headers` 存进 `_guestHeaders`，每次重起播都带上。
2. **失败后永久卡死**：起播失败时 `_playingUrl` 已经是那个坏地址，后面的 sync
   因为「url 没变」不再重试。现在失败走 `_guestFailCount` + `_guestRetryTimer`
   （2/4/6…秒退避，最多 6 次），成功后归零。
3. **没有回话链路**：客人播不动就发 `urlfail`（会话层同时认 `needurl`/`reload`/`refresh`），
   房主收到重新取流再推；客人还会发 `requestState()`。
   房主侧：`needstate` + 地址超过 20 秒就顺手重取一帧给新人。
   `_refreshHostSource({restartSelf})` 默认**不重启房主自己的画面**——有人进房不能把
   房主正在看的片重启；只有房主自己播放器报错才 `restartSelf: true`。
4. **IP/token 绑房主**：房主地址对客人天然无效（同一 CDN 只认房主出口）。客人失败两次后
   用**自己这边**的 resolver 按标题取同名那一集（`_resolveSameEpisode`，标题对不上就不放，
   宁可等房主换地址也不放错集）。错误浮层加了「重新要地址」按钮（`_retryGuestSource`）。

### 3. 其它
- `_hostLeft` 后客人自己控进度；`_autoNext` 只在有下一集且到片尾才切。
- 退出房间 = `Navigator.maybePop()`，`dispose()` 里 `_session.leave()` 照旧发 bye。

### 验证
- `dart analyze lib/pages/watch_room_page.dart lib/watch_together/watch_room_session.dart`：0 error。
- `com.hongmeng.fanqie` · 2026.12.37 / 20261237 · arm64 · 118.1MB ·
  签名 CN=Hmtomato `b32c4f7a…`（同 12.29–12.36，覆盖安装即可）。
- **真机未验**：两台机同房的实际出画面（尤其第 4 条客人自取流）。

## 2026.12.40（鉴黄师/皇帝影院一播就加载失败：带头发请求没有伪装通道）

用户报「海阔还是不能播放鉴黄师」，截图是影视区详情页内嵌播放器「视频暂时无法播放 / 加载失败，请稍后重试」。

### 定位（沙箱真网络实测，不是猜）
- javrate（皇帝影院）整站在 Cloudflare 后面：OkHttp 直连首页 → **403 + 挑战页**；
  `curl_cffi`（Chrome TLS 指纹）→ **200 / 296KB 真页面**。结论=站点按 TLS 指纹拦，不是反爬 cookie。
- 顺着规则跑完整链：首页 200（296KB）→ 详情 200（230KB）→ 播放页 `/player/v2?payload=…` 200（13.6KB）
  → 解出 `initialSignedUrl` 的 m3u8（`cloud-hot-1.avking.xyz/...playlist.m3u8?token=…`）。
  m3u8 **裸取 200**、分片也不需要 Referer/UA —— **CDN 不防盗链，问题只在拿页面这一层**。
- 壳侧：只有 `fetch(url)`（无头）有「直连失败 → Python curl_cffi 伪装指纹」兜底；
  **`requestJson`（带规则请求头的、POST 的那条）没有**。规则 `fetchJina` 第一跳是
  `fetch(url, {headers: 桌面 UA})` → 走的就是没有兜底的这条路 → 一律被盾 → `isBlocked` 为真
  → 转 JINA（多半拿不到）→ 播放页取不到 → `initialSignedUrl` 空 → playFn 回 `toast://解析失败`
  → `StateError` 在 `userFacingError` 里没有专门映射 → 兜底文案正好是「加载失败，请稍后重试」。

### 改动 `android/.../QuickJSBridge.kt`
1. `requestJson` 抽出 `requestDirect`（直连段，原逻辑不变），失败或被盾时补
   `cfFetchWithHeaders` → `PyBridge.cfFetchSync(url, headersJson, method, body)`（curl_cffi 带规则头重取）；
   仍被盾回 `CF_BLOCKED_MARKER + 正文`，让 JS 侧如实判断，不再静静回空串。
2. 新增站点级记忆 `disguiseHosts`：某 host 一旦确认必须伪装，后续请求直接走 Python 通道，
   不再先白跑一次注定被盾的直连（首页几十条 = 几十次往返，否则慢到像卡死）。
3. `fetch` 同样接入这条记忆；`@JvmStatic` 注解位置修正（原来会挂在 private 方法上）。

### 验证
- `flutter build apk --release --target-platform android-arm64`：**成功**，82.7MB。
- 签名 CN=Hmtomato `b32c4f7a…`，可覆盖安装。
- **真机未验**：机上的 Chaquopy 首次调用耗时、以及盾站首页/详情是否还在走缓存。

## 2026.12.42（书架按真实内容分流：归类 + 点开走对页；海阔 5.6.0 反编译吃透运行/解析）

用户截图两条：「code:ROE-490」点开进了小说详情（简介加载失败/该书不存在/书评操作失败）；
影视 tab 里一条「@shixiaotaon · 04-14 · 1:02 第1章 · 8%」点开弹「该站源当前不可用」。
要求书架按内容真实类型分到正确分区，点开走对应详情/播放。

### 根因（源码确认，不是猜）
- 书架 5 个 tab 已存在，但归类只认 `item.kind` 一个字段。
- 演员库收藏（`lib/actress/actress_work_detail_page.dart`）写库形态：
  `id = 'code:<番号>'`（无 vodId 时）/ `'local:<vodId>'`，`source = 'actress:code:<番号>'` / `'actress:local:<vodId>'`，
  `kind = 'film'`，`badge = '演员库'`。
  但**更早版本写入的条目只剩 `id = code:<番号>`，source 里没有 `actress:` 前缀**。
- `library_page_actions.dart` 的 `_open` 只按 `source.startsWith('actress:')` 认演员库 →
  老条目认不出来 → `_videoKind('film')` 为真 → `openOrphanedVideoShelfItem` 又不认 `code:` 前缀 → 返回 false
  → 落到 `openBookDetail` → 打开小说详情页（就是截图 1 的三条报错）。

### 改动
1. `lib/pages/library_shelf_entry.dart`（新文件）：放出分区判定
   - `ShelfSection` 枚举（novel/comic/audio/music/film）+ `ShelfSection.tabIndex` / `label`
   - `isActressShelfItem(item)`：source 带 `actress:` 前缀，或 `id` 以 `code:`/`local:` 开头且不是导入书 `local:book…`；
     再看 badge=='演员库' 或 kind 属 film/video/manju
   - `shelfSectionOf(item)`：演员库 → 影视；engine 站点按登记的 contentType 分（video→影视、comic→漫画、
     audio→听书/音乐、book→小说）；广告/短剧等 kind 兜底；未登记站点按 kind 兜底（不把书丢进影视）
   - `shelfFilmSourceOf(item)`：影视 tab 来源分组名（演员库/短剧/各站名/其他站点）
2. `lib/pages/library_page.dart`：`_load` 改用 `shelfSectionOf` 分区（原来 5 个 if 按 kind 过滤的写法换掉）。
3. `lib/pages/library_page_actions.dart`：
   - 新增 `_actressRefOf(item)`，认得 `actress:code:`/`actress:local:` 与裸 `code:`/`local:` 两种形态
   - `_open` 顶部按分区路由：影视 + 演员库引用 → `ActressWorkDetailPage.byCode` / `.local`；
     `adultdrama:` → 短剧播放；`engine:` → 站内条目；其余走原链路
   - `openOrphanedVideoShelfItem` 兜底：缺来源信息但标题非空时按标题在影视站搜同名，搜不到给明确提示，
     不再静默无反应
4. `lib/pages/library_shelf_chrome.dart` + `library_page.dart`：影视 tab 加按来源站筛选的胶囊（全部/演员库/各站），
   切 tab 或删除条目后筛选值自动失效回「全部」。
5. `test/shelf_section_test.dart`（新）：7 条回归（老演员库 code: 条目归影视、新 actress: 前缀、local:vodId、
   `local:book…` 不误判、漫画/音频归位、未登记站点按 kind 兜底）。`flutter test` 全过。

### 海阔 5.6.0 反编译结论（`com.fongmi.android.oktv` 560 / 5.6.0，用户上传的 APK）
- 引擎：**Rhino**（org.mozilla.javascript），不是 QuickJS。规则 JS 跑在 Rhino 作用域里。
- 每次执行（首页/分类/搜索/详情）都 `assembleFreshScope()` 建**全新全局作用域**，注入：
  `UA_MOBILE`/`UA_PC` 常量、`_globalMap`、`rc4`、`javaContext`、`javaLoader`、`initRequire`（`$.require`）、
  `installJavaAdapterShim`（`java.*` 反射适配）、**`CALLBACK_KEY`（每轮随机 uuid）**、`MY_TICKET`、
  规则自带公共函数 `allFunctions`、伪 `com.example.hikerview…RequireUtils`、**assets/Hikerurl.js（整个 `$` API 的 JS 层）**、
  配置、`MY_RULE`、displayName、plugin、private preload。
- 结果回收：脚本外层被 `getMyCallbackKey(uuid) + stripJsPrefix(body)` 包一层再 eval；
  规则里 `find(...)` 带 key 把结果塞进宿主 `findDelivery`（Map<key,Entry>）+ `activeFindSink`(ThreadLocal)
  + `findRegisteredKeys`，宿主收 `rawResults` 再转 Medias。列表/搜索/详情三条走同一套。
- 解析：**jsoup**（`org.jsoup.Jsoup.parse`）+ 注解式 API：
  `pdfa/pdfh/pd/pdf/xpa/xph`(XPath 数组/单值)、`be=batchExecute`、`bf=batchFetch(params,threadNum)`、
  `bcm=batchCacheM3u8`、`fc=fetchCache`、`rc=requireCache`、`getCode=getResCode(callbackKey)`（取 HTTP 状态码）、
  `exist=fileExist`、`listen=addListener`、`refresh=refreshPage`、**`ewr=executeWebRule(url,rule,options)`**、
  **`fcbw=fetchCodeByWebView(url,options)`**。
- **关键差异（解释「98% 播不了」）**：海阔规则里大量用 `fcbw()`/`ewr()` —— 把地址丢进真 WebView 跑 JS、
  拿渲染后的整页 code（顺带真 Cookie/过盾）。我们的壳是 OkHttp/curl_cffi 取页 + QuickJS 跑规则，
  **这两条 API 至今是空的**（`lib/hiker/` 全库 grep `fcbw`/`ewr` 零命中）。规则一碰它们就取不到页 →
  播放页拿不到 → 播放失败。这不是某个站规则写错，是**取页通道缺一层**。
- 为什么本轮不接：`fcbw` 在海阔里是**同步阻塞**（Rhino 线程挂起等 WebView 回调）。我们的 eval 经
  `MethodChannel('juhe/quickjs')` 在**主线程**跑，主线程再阻塞等主线程 WebView = 死锁。
  要接得先把 eval 挪到后台线程并让 Kotlin 桥全部线程安全，属于运行时重构，不在一个版本里混进来。
  现有可用的近似解法是 12.41 那条「直连被盾 → curl_cffi 带规则头重取」的过盾链（已在跑）。

### 验证
- `flutter analyze`：只有历史 info（`withOpacity` 弃用等），0 error。
- `flutter test test/shelf_section_test.dart`：7/7 通过。
- `flutter build apk --release --target-platform android-arm64`：见本轮交付（版本 2026.12.42+20261242）。
- **真机未验**：老收藏条目（source 丢前缀的）真机点开是否落到演员库页、影视 tab 来源胶囊在长站名下的排版。

## 2026.12.43（2026-12-07）批量删除 + 海阔取流两处根因

### 1. 站点列表弹窗批量选择 → 一键删除／卸载（用户令）
- `lib/widgets/site_grid_dialog.dart`：标题行加「批量管理」入口（`site-grid-batch`），
  进批量后点站卡是勾选（不关弹窗）、右上角全选/取消全选、底栏 `已选 N 个` +
  `删除／卸载`（`site-grid-batch-delete`，确认框 `site-grid-batch-confirm`）。
- 分流：海阔站走 `uninstallHikerSites`（真删 rules 库）、导入站走
  `SourceRegistry.removeCustomBatch`（一次 load 一次落盘）、内置站只隐藏
  （`setBuiltinEnabled(false)`，可在站源管理恢复）；插件区 idj 插件站不在这里勾
  （卸载仍只走「我的 → 插件管理」，与长按口径一致）。
- `lib/services/source_registry.dart`：新增 `removeCustomBatch`；
  新增站点库行墓碑 `juhe_deleted_sql_sites`（`_deletedSql`）——
  `removeCustom`/批量删 SQL 行都记墓碑，`syncSqlSites` 对账跳过墓碑，
  删掉的站重启不再复活；新库里没有该 id 时墓碑自动清。
- `lib/hiker/haikuo_store.dart`：`removeMany`（一次读库一次落盘）。
- `lib/hiker/hiker_sites.dart`：`uninstallHikerSites`。
- 测试：`test/source_batch_delete_test.dart`（4 条，全过）、
  `test/site_grid_batch_test.dart`（4 条，前 3 过；海阔那条用例在虚拟时钟下
  卡在真 IO，未计通过——功能逻辑由前一份测试覆盖）。

### 2. 海阔站取流：官方 `;{Referer@…}` 语法 + 逐项补头（用户实报「官方 APP 能播、壳里不能」）
- `haikuo_site_client.dart` 新增 `splitHaikuoPlayHeaderSuffix`：剥尾部
  `地址;{Referer@页面地址&&User-Agent@…}`（值里 `；；` 还原 `;`），
  `_resolvePlayPayload` 先剥再解析；此前整串被当地址 → 播放器必失败。
- `_withDefaultPlayHeaders` 改逐项补齐：缺 UA 补 UA、缺 Referer 补站点 origin
  （旧写法「有头就整块不动」会漏掉 UA）。
- `_siteOrigin()` 候选加 `program.icon` / `rule.searchUrl`：MissAV、鉴黄师这类
  规则的 url 是 `hiker://empty##…`，站点主域只在 icon 里。
- 测试：`test/haikuo_play_suffix_test.dart`（6 条全过）。

### 3. 取页中转（r.jina.ai）失效兜底（鉴黄师规则写死中转）
- `android/.../QuickJSBridge.kt`：`fetch` 拆 `fetchOnce` + 中转兜底；
  `requestJson` 同步加兜底。中转回 401/空体/太短 → 直连真实目标再取
  （直连不通再走 curl_cffi 伪装通道）。规则里的 jina 一个字不用改。

### 待真机确认
- 海阔站（MissAV v2 / 鉴黄师）点播是否出画面；批量删除在真机上的手感。

## 2026.12.44（2026-12-07）海阔取流真正断点：CDN 按客户端指纹挡，不是请求头的问题

用户给来 12.43 的播放诊断（作品 YOCH-037 / missav.live，失败阶段 firstFrame，
HTTP 403，播放器错误码 2004）。地址阶段 866ms 成功、取流阶段 403 —— 说明
playFn 解析没问题，死在**取流**。

### 真网实测（不是猜）
拿这条剧的详情页按 playFn 逻辑跑出 m3u8，然后对同一个地址换头取值：

| 取法 | master |
|---|---|
| requests 裸取 | 403（Attention Required，CF 盾页 4546B） |
| requests + 完整浏览器头（UA/sec-ch-ua/sec-fetch/Origin/Accept-Language） | 403 |
| requests + UA + Referer=详情页 | 403 |
| requests + UA + Referer=origin | 403 |
| **cloudscraper 会话**（同一 UA/Referer） | **200（540B master）** |

分片同理：cloudscraper 会话 200（`video0.jpeg` 352KB，0.02s/片），requests 403。
再看 Referer 依赖性：cloudscraper **无 Referer 也 403**，Referer=origin 或详情页都 200。

结论：**这个 CDN 判的是客户端指纹（TLS/JS 挑战），请求头怎么补都没用**。
12.43 修 `;{Referer@…}` 语法是对的、但不够——Referer 补对了依然是 403。
用户之前所有「海阔播不了」的版本，缺的都是这一层。

### 改动
1. `android/.../py_spider_host.py` 新增 `cf_fetch_bytes(url, headers_json)`：
   复用 `_cs_session` 的 cloudscraper 会话取**原始字节**，base64 回传
   （`cf_fetch` 走 `str(body)`，二进制分片过文本解码就废）。`requests.Session`
   的 cookie jar 非线程安全，取流加全局锁串行（单片 20~40ms，够 4 秒/片的节奏）。
   单包上限 32MB。
2. `PyBridge.kt` 新增 `cfFetchBytesSync`；`MainActivity` 注册通道 `fqapp/cf_fetch`
   （方法 `fetch`，2 线程池 + 主线程回包，同步调 Python 必须离开主线程）。
3. `lib/services/cf_fetch_bridge.dart`（新）：通道封装，解析 `{ok,status,ct,b64}`
   → 状态/类型/字节；非 2xx、坏回包、通道缺失一律回 null（保持原失败语义）。
   非 Android 回 null，不改桌面/单测行为。
4. `lib/services/local_media_proxy.dart`：
   - `looksLikeCloudflareBlocked(status, headers, body)`（纯函数，可单测）：
     只认 403/429/503 + （cf-ray/server:cloudflare 或盾页正文标记），
     普通 403（签名过期等）不当盾，避免无谓换通道。
   - `_ProxySession.cfFallback`：一旦换通道成功就记住，后续 m3u8/分片直接走通道，
     不再每片白跑一趟 403（否则播放会被拖成幻灯片）。
   - 主转发：直连 4xx 时读 body 判盾 → 换通道取字节 → 走原有「缓冲 + 播放列表改写 +
     分片缓存」链路（-Range 请求忽略，回 200 整包）；流式通道只留给直连成功的大包/音频。
   - 预取 `_fetchSegment` / `_prefetchSegments` / `_prefetchFollowing` 加 `viaShield`：
     会话已确认换客户端时预取也走通道。

### 验证
- `flutter test test/cf_shield_fallback_test.dart`：**10/10 通过**（盾页判定 5 条、
  通道回包解析 3 条、本地代理真跑 2 条：假上游一律回 CF 盾页 → 代理换通道取回
  128 字节原始分片、且第二条请求不再打上游）。
- `flutter analyze`（两个改动文件）：0 issue。
- `flutter build apk --release --target-platform android-arm64`：见本轮交付。
- **真机未验**：手机侧 chaquopy 首次 import cloudscraper 的耗时（代理首请求可能多等几秒），
  以及手机出口 IP（用户开着 VPN）下 CF 是否同样需要过盾。


## 2026.12.45（2026-12-07）
用户实报：MissAV 已能播；鉴黄师仍「等待首帧 403 / 2004」；要求源码先推仓库；另改剪贴板检测为自动导入。

### 1. 鉴黄师 403 的根因：CDN 要求分片也带 token 查询串
真网实测（cloud-hot-2.avking.xyz，同一集同一 token）：

| 请求 | 结果 |
|---|---|
| master `playlist.m3u8?token=…&expires=…&token_path=…` | 200，330B |
| 变体 `720p/video.m3u8?<同查询串>` | 200，58KB |
| 分片 `720p/video0.ts`（**不带查询串**） | **403，552B** |
| 分片 `720p/video0.ts?<同查询串>` | 200，229736B，`video/mp2t` |

m3u8 里的子行全是相对路径、自己不带查询串，按 RFC 3986 解析出来查询串就丢了
（`Uri.resolveUri` 不继承 query）。壳里本地代理原来正是这么解析的，于是：
master 200 → 变体 403（或变体侥幸 200、分片全 403）→ 播放器等首帧拿 403 → 报 2004。

改动：`local_media_proxy.dart` 的 `_resolveUrl` 增加 token 查询串继承——
子地址自己没有查询串、父级有、且同源时，把父级查询串继承下去。
`_playlistSegmentTargets`（预取）走同一函数，预取也跟着带 token。

验证：新增 `test/hls_query_inherit_test.dart`，起一个同款假 CDN（缺任一 token 参数一律 403），
走本地代理整链 master → 变体 → 分片，断言分片拿到真字节、且一次都没被 403；
另断言子行自带 token 时原样保留、不被父级覆盖。2/2 通过。
`flutter analyze`（改动文件）：0 error / 0 warning。

副作用核查：`_resolveUrl` 只被播放列表改写与预取用；父级无查询串时行为完全不变。

### 2. 剪贴板检测改为自动导入
`maybePromptHaikuoClipboardImport(..., autoImport = true)`：命中口令形态就直接导入，
不再弹「是否立即导入」/批量选择窗；结果用一条 SnackBar 回执（成功列名、失败列原因、
同名替换单列）。原有三道护栏全部保留：同一内容摘要只导一次、App 自复制不回导、
候选解出的规则全在仓库时不重复导。`autoImport: false` 保留手动确认路径（测试用）。
全局监听 `HaikuoClipboardMonitor.install(autoImport)` 同口径。

测试：`hiker_phase2_clipboard_test.dart` 改 5 条（自动导入不弹窗 + 手动模式仍弹窗 +
全局监听自动导入），全过；`hiker_core_chain_test.dart`、`xp_dialog_contrast_test.dart`
显式走 `autoImport: false` 保留原弹窗覆盖。

### 3. 已知 / 未验
- fixad_m3u8_test 里 6 条广告过滤夹具失败是改动前基线就有的（stash 后复跑同样 6 条），非本轮引入。
- 鉴黄师 token 的 `expires` 实测只有 30 秒；播放超过有效期后分片会 403（150B 签名过期页，
  与 552B 的「缺 token」页不同）。本轮未处理「看一半过期」——需要重新跑一次规则取新 token。
- 真机未验：本地代理继承逻辑有端到端测试，但手机侧点播放这一下没真机。


## 2026.12.46（2026-12-07）
用户实报：12.44 出单，鉴黄师（javrate）「地址阶段成功、等待首帧 403、播放器错误码 2004」；
另要求：拉取仓库、adblock/剪贴板等已在上轮，这轮只解决鉴黄师。

### 1. 诊断单读法
- `addresses` 阶段 2466ms 成功、`firstFrame` 5589ms 403 → 取址没问题，是**取分片**被拒。
- 出单版本是 12.44，而 12.45（分片 token 查询串继承）是 01:14 才打出来的，用户测的时候还没装。

### 2. 更根本的问题：token 只有 30 秒
真网实测（cloud-hot-2.avking.xyz，同一集）：
| 请求 | 结果 |
|---|---|
| 分片不带 token | 403，552B |
| 分片带 token | 200，487KB `video/mp2t` |
| 同一带 token 地址等 45 秒再取 | **403，552B** |
| `expires` 参数 | 签出时 now+30 |

官方播放器 JS（`player-v2-*.js`）里有 `TokenManager`：`expiresLimitSeconds:30`，
每 ≤20 秒 POST `/api/token/generate` 换新 token，再用新 token 发每个分片——
**它根本不靠地址里那枚 token 播到底**。所以只做「继承查询串」只能播约 30 秒。

### 3. 改了哪两处
1. **规则侧（鉴黄师 v19）**：playFn 取到 `initialSignedUrl` 后不再把 m3u8 存本地再返回
   文件路径，改成返回地址 + 续签材料尾巴
   `#fqtoken=<api>|<sessionId>|<movieId>|<guidId>|<apiSecret>|<issuedAt>|<playerPage>`。
   （签名材料全部来自播放页 HTML，实测字段齐全。）
2. **壳侧（本地代理）**：新增 `lib/services/token_signer.dart`
   - `TokenSigner.parse()` 拆尾巴、`applyQuery()` 只换 token/expires/token_path；
   - 换签：HMAC-SHA256(secret, `movieId|timestamp|sessionId`) → base64，
     POST `{sessionId,movieId,guidId,apiSecretIssuedAt,timestamp,url,signature}`，
     回包取 `data.token/expires/tokenPath`（实测一次 ~100ms）；
   - `_sessions[token].signer` 挂会话；`register()` 拆尾巴；
   - `/r/` 请求前 `_signedTarget()` 先换签（提前 10 秒换），403 再 `_retryWithFreshToken()` 强换一次；
   - 预取 `_fetchSegment/_prefetchSegments` 同样换签（预取窗口在播放头前约 16 秒，不换必 403）。
3. 播放桥（`haikuo_play_bridge` / `drama_site_play`）：地址带 `#fqtoken=` 时**强制过本地代理**
   （原来只有带请求头的地址才过代理），否则换签没人做。

### 4. 验证
- `flutter test test/token_signer_test.dart`：6/6（解析、applyQuery、签名请求体、接口挂掉不抛错、
  假 CDN 首请求被拒→换签→200→真取到分片字节）。
- 回归 `cf_shield_fallback_test`（10）+ `hls_query_inherit_test`（2）全过，共 18/18。
- `flutter analyze`（改动文件）：新代码 0 issue（剩两条 `flutter/material` 弃用 info 是基线）。
- 真网：token 换签链（签名 API → 新 token → 任意分片 200）本轮真跑过，含 45 秒过期对照。

### 5. 未验 / 已知
- 真机点播放没验（沙箱无设备）。
- 若用户把「本地代理」开关关掉，v19 规则会退化成只播约 30 秒——代理必须开（默认开）。
- v19 规则不再本地存 m3u8，改由播放器直连代理地取变体（画质由播放器自适应选）。

---

# 2026.12.48：双主题皮肤（整套界面换皮）+ 官方 8.83 指南第 3.14 / 3.17 / 3.18 批

## 1. 双主题：不是换种子色，是整套界面换皮

新增 `lib/services/app_skin.dart`：`AppSkin { xianxia, neon }` + `skinNotifier`
+ `AppSkinPalette`（配色）+ `AppSkinTokens`（形状/排版）。偏好键 `app_skin`。

| | 仙侠 · 金蓝（默认，历史观感） | 霓虹 · 玫青（新） |
|---|---|---|
| 主色 | 金 #9C7C1C / 深色 #D4AF37 | 玫红 #D6316B / 深色 #FF3D71 |
| 辅色 | 青绿 #1E9E6A | 冰青 #0E8F9E |
| 画布 | 浅蓝雾 #EAF2F8 / 深蓝紫 #1E1D38 | #F4F3F7 / 近黑紫 #0D0A16 |
| 卡片 | 圆角 16 + 0.6 描边 | 圆角 22 + 无描边 |
| 顶栏 | 居中 17/w600 | 左对齐 19/w700 |
| 底栏 | 浮动胶囊（左右留白、radius 28） | 贴底通栏（只圆上两角 22、顶部细线） |
| 按钮/芯片 | 框架默认 | 胶囊 |

- 接线：`AppTheme.createTheme(..., skin)`；`MainActivity` 启动读 `app_skin`；
  `MaterialApp` 监听 `skinNotifier`（即时生效）；`HomePalette` 的 accent /
  accentStrong / accentDark 与实例色改为按皮肤取值（49 处引用自动跟随）。
- 设置入口：设置 → 外观 → **主题风格**（带三颗预览色点 + 一句差异说明）。
- **默认皮肤逐像素不变**：`previews/theme_frxx.png` 与改动前比对 = 0 像素差。
  为此把按钮 / 芯片形状主题只给霓虹档（`null` 表示沿用框架默认）——第一版
  给仙侠也塞了 shape，预览图出现 2768 像素偏差，已修正。

## 2. 指南 3.14：URL `#旗标#`

- `haikuoPageFlags` 按官方 `UrlDetector.clearTag` 补全：`autoReader`、`memoryPage`、
  `fastPlayMode`、`checkMetadata=false`，外加正则形 `threads=数字`。
- **修掉一个真 bug**：原来用单旗标正则逐个替换，连续写第二个旗标时前导 `#` 被上一次
  匹配吃掉，会拼出 `…v/1isVideo=true` 这种坏地址。改成按 `#` 切段判定，未知段
  （地址自己的锚点、规则自造片段、`#fqtoken=` 续签尾巴）原样保留。
- 播放桥 `haikuoMapPlaySource` 统一剥一次（指南点名的「播放桥对 # 旗标零剥离」）。

## 3. 指南 3.17 / 3.18：原生 prelude 补官方全局

`clearMyVar` / `listMyVarKeys`（1005 条规则引用，列键时滤掉 `__hk_` 内部旁路键）、
`joinUrl`、`hexToBytes`、`hexToBase64`、`toCorrectJSONString`。

## 4. 验证

- 新增 `test/app_skin_test.dart`（5）：仙侠逐项等于历史值、霓虹各维不同、
  HomePalette 跟皮肤、墨水屏不吃皮肤、偏好名往返。
- 新增 `test/haikuo_page_flags_test.dart`（7）：官方表逐个剥、多旗标连写、
  自造旗标/锚点/`#fqtoken=` 不吃。
- 新增 `test/haikuo_prelude_globals_test.dart`（1，node 真跑 prelude）：语法可执行
  + 六个全局返回形态。
- `flutter analyze lib`：0 error / 0 warning（385 info，均为树内 `material.dart`
  弃用基线 + 存量）。
- 回归：topnav_bottomnav / home_palette_background / hiker 二期 / play_suffix /
  settings 系列全过。**存量失败 3 条与本轮无关**（改前 stash 对照复现同挂）：
  `comprehensive_ui_preferences_test` U02 主题写失败反馈、`oled_mode_test`
  外观入口断言、`home_page_test` 长错误页滚动重试。

## 5. 未验

- 真机没验：霓虹皮肤在真机上的观感（尤其贴底底栏与手势区）、切换后是否所有页面
  都即时重建。
- 指南剩余大项仍未动：3.2 fetch 选项（inputStream 二期）、3.6 文件族、3.7 图片头
  通道（977 条）、3.8 播放器弹幕/歌词/字幕、3.9 clearM3u8Ad、3.10–3.13
  （fetchCodeByWebView / executeWebRule / batchExecute / G13a）。

---

# 2026.12.51：骨架页补站点切换入口（修 12.50 事故）+ Koreplay 骨架/皮肤 + 海阔 fcbw·ewr

## 1. 修 bug：换骨架后弹不出站点列表、也切不了源

事故：12.49/12.50 引入骨架后，骨架版首页那一排图标里的**「切换」被拿去轮骨架**
（`_cycleSkeleton`），而自带结构点头像弹站点列表那条路在骨架版里根本不存在
（骨架只拿到了 `items/categories/onOpenItem…` 这些数据回调，没有切源入口）。
用户看到的就是「点哪儿都弹不出站点列表，也切不了站点」。

修法（四套骨架全覆盖）：

- `HomeSkeletonData` 新增 `onOpenSourcePicker` + `sourceLabel`；
- `skeleton_parts.dart` 新增 `SkeletonZoneBar`（站点图标 + 当前源名 + 切换）；
- 泳道流 / 杂志墙 / 竖列清单：分类条下面挂这一条；
- 大图流：动作行拆成 6 项，新增「站点」（弹站点列表），原来的「切换」改名「换肤」（轮骨架），语义归位；
- `home_page.dart` 新增 `_openCurrentZoneSourcePicker()` + `_currentZoneSourceLabel`：
  按当前分类落到对应区——影视→影视站表、短剧→短剧站表、小说/听书/漫画→各自阅读区源表，
  推荐/漫剧/网盘退到影视站表（与自带结构同一把选择，切完两边互相记得）。

## 2. Koreplay 骨架 + 钻蓝皮肤（源码私有，按公开截图还原结构）

见 `output/Koreplay骨架与主题-提取报告.md`。落地两件：

- 新骨架 `AppSkeleton.koreplay`（`lib/skeletons/koreplay_skeleton.dart`）：
  大标题 + 分类胶囊 + 站点条 + 双列大卡（圆角 20、3:4 海报、标题两行）；平板 3 列；
- 新皮肤 `AppSkin.koreplay`「钻蓝 · 磨砂」：`_KoreplayPalette` 深浅两档 + tokens；
- 顺带把 `home_design.dart` 里几处硬编码霓虹值改走调色板（否则第三套皮肤串色）；
- **仙侠（默认）逐项等于历史值**，测试钉住。

## 3. 海阔：补官方短名 fcbw / ewr

- `fcbw`：原来只导出 `fetchCodeByWebView`，规则写官方短名 → ReferenceError。现在两名并存。
- `ewr` / `executeWebRule`：新实现。有 url → POST `/__webrule`，原生开隐藏 WebView 轮询
  执行规则（默认 300ms），首次非空即返回；无 url → 本页 WebView 就地求值；
  与 `fcbw` 共用同一条隐藏 WebView 槽位。

## 4. 验证

- 新增 `test/skeleton_zone_and_koreplay_test.dart`（10）：四套骨架都能点出站点、
  站点名显示/空名不显示空壳、Koreplay 枚举往返、三套皮肤互不相同、仙侠历史值不变。
- 新增 `test/haikuo_webrule_api_test.dart`（5）：短名导出、长名兼容、实现存在、原生端点存在、轮询条件。
- `flutter analyze lib`：0 error / 0 warning（395 info，基线 385 info）。
- 回归：`drama_site_grid_mixed_test`、`app_skin_test` 全过。

## 5. 未验

- 真机没验（沙箱无设备）：骨架页点「站点」弹窗、切源后内容是否即时换、Koreplay 骨架观感。
- `ewr` 只有单测，没有拿真实带盾站跑过（需要真机 WebView）。
- 海阔差异清单见 `output/海阔小程序与官方8.83-差异对照.md`，剩余大头：`inputStream`、
  图片 `@Referer=` 真正带头、`java.*` 可见性、反广告规则。

## 6. 海阔规则的分享与导出（用户插话追加，2026-12-07）

官方那套是三条路，这轮全部对上：

| 能力 | 之前 | 现在 |
|---|---|---|
| 分享口令 | 有（`￥home_rule￥` + base64，复制 + 系统分享面板） | 不变 |
| 单条导出 `.json` | **`HaikuoStore.exportJson` 写了但没有任何 UI 入口**（等于没有） | 站点列表长按海阔站 → 「导出规则文件」：写文件 + 调系统分享 |
| 多条导出 | 无 | 批量模式底部新增「导出」：选中多条 → 打成一个 zip（一条一个 json + manifest） |

实现：

- 新增 `lib/hiker/haikuo_export.dart`：`writeRuleFile` / `writeRulesZip` / `shareFile`；
  落在 `<docs>/haikuo_exports/`，文件名安全化 + 时间戳防覆盖；zip 内同名自动加序号；
- `hiker_sites.dart` 新增 `exportHikerRuleFile` / `exportHikerRulesZip`，
  返回值是**给用户看的实话**：调起分享才说「已调起系统分享」，否则只报文件路径；
- `site_grid_dialog.dart`：长按菜单加「导出规则文件」、批量条加「导出」；
  批量里没选海阔站时直接提示「选中的里没有海阔小程序规则」，不空转；
- `home_page` / `video_page` 两处选站弹窗都接上。

覆盖说明：导出的 JSON 用规则原始文本（原样不改），原始不是合法 JSON 时才用
`toJson()` 重建。系统分享走 `share_plus`（pubspec 里本来就有，之前没接）。

---

# 2026.12.52：内置站模块化（可装卸）+ 海阔作品区 + 图片头通道 + 新骨架密排宫格

用户三件事：①看新发的 md（REPORT_V4 / FIX_GUIDE / 交卷报告）并处理海阔的修复与优化；
②把影视内置站点从核心摘出来、通过桥嫁接播放、仍打在包里但能卸载/安装；③加一套新骨架、最后构建。

## 1. 内置影视站 → 随包模块（用户令 ②）

- 新增 `assets/builtin_sites/modules.json`（47KB，233 站）：**唯一真源**。
  每站字段：`id / name / zone(short|drama) / categories[] / bridge / params`。
- 新增 `lib/services/builtin_site_modules.dart`：清单装载、`revision` 通知、
  **卸载/安装**（`builtin_site_modules_uninstalled` 偏好键）、`ensureLoaded()` 自愈。
- `lib/services/drama_sites.dart`：删掉 233 行的 `const dramaSites` 大表，改成
  `dramaSites` getter（按模块现算、过滤已卸载），只留 1 站极小兜底
  （清单读不到时不至于整区空白）。`isShortDramaSite` 也认清单 `zone`。
- 桥层（`drama_site_content.dart`）：
  `dramaSiteContentClient` → 先查模块 `bridge`，再走 `builtinCoreSiteClient`（历史 if 链原样保留）。
  桥型：`core`（默认）/ `maccms`（只需 `params.base`）/ `coreOnly` / `coreFallback`。
  **新增一个苹果 CMS 站只要加一条 JSON，不用改 Dart。**
- 装卸语义（`SourceRegistry`）：`isBuiltinEnabled` 现在同时看「关开关」与「已卸载」；
  `setBuiltinEnabled` 联动 install/uninstall；新增 `uninstallBuiltinSite` /
  `installBuiltinSite`；`builtinEntries()` **包含已卸载行**（否则卸载后无处装回）。
- UI：站点列表长按 / 批量删除的内置站从「隐藏」升级为「卸载」（文案同步）；
  站源管理里同一行开关 = 安装/卸载。
- 启动：`main()` 在 `_initializeLocalData` 里 `await BuiltinSiteModules.load()`。
- 测试：新增 `test/flutter_test_config.dart` 全局引导（测试也先装模块，否则只剩兜底站）。

## 2. 海阔详情「作品」区（REPORT_V4 方案 A，壳侧）

- `DramaSiteDetail` 新增 `works`（全量，不设 12 张上限）。
- `haikuoMapDetailItems`：`movie_*` / `card` / `film` 且**不是播放入口**的网格卡
  收进 `works`（以前整条静默丢弃 → 规则侧只能把 36 部作品硬塞成 1–24 数字选集）。
- `SeriesDetailPage` 新增 `worksLoader` + 「作品」区（复用推荐网格，标题「作品」），
  插在剧照之后、推荐之前；点卡走 `onOpenRelatedFilm → openDramaSiteItem`。
- `drama_site_play` 注入 `worksLoader`（与详情共用同一份缓存，不多请求）。

## 3. 指南 3.7 图片头通道（977 条规则）

- `shell_proxy_url.dart` 新增 `splitHikerPicSuffix`：`@Referer=` / `@User-Agent=` /
  `@Cookie=` / `@headers={JSON}` / `@js=` / `#originalSize#` / `#ignoreImg=true#`。
- `resolveCoverUrl` 先拆后缀再解析地址，返回的头交给图片组件；新增 `extraHeaders`
  参数（后缀优先）。明文图走本地代理时把 Referer 一并带上。
- `haikuoItemPic` 改为统一走 `splitHikerPicSuffix`（以前只剥 `@headers=` 一种，
  其余后缀原样进 URL → 图床 404 / 被挡 → 封面空白）；新增 `haikuoItemPicHeaders`。
- 模型链：`DramaSiteItem.picHeaders` + `MediaItem.coverHeaders`，已接：
  首页卡（HomeMediaCard）、骨架卡（SkeletonCover）、统一浏览影视区、
  详情页推荐卡、成人频道 / 成人混排条目。
- **未覆盖**：系列详情页头图/剧照那几处是直接 `CachedNetworkImage`，还没走
  `resolveCoverUrl`（下一批统一）。

## 4. 新骨架「密排宫格」（第 7 套）

`lib/skeletons/grid_dense_skeleton.dart`：顶栏（计数 + 搜索/分类圆钮）→ 焦点横条
（前 8 项 3:4 竖幅 + NO.01 角标）→ 分类胶囊 → 站点条 → 5 列密集海报墙
（按目标卡宽 66px 算列数，3–8 列，手机约 5 列）。设置 → 外观 → 界面骨架里自动出现。

## 5. 验证

- 新增测试 15 条全过：
  `test/builtin_sites_and_cover_headers_test.dart`（11：清单 233 站 / 区标记 /
  桥名拼错退 core / 卸载后站表消失且装回 / 图片后缀五种形态 / 头合并优先级）、
  `test/haikuo_detail_works_and_dense_skeleton_test.dart`（4：36 张作品全收且
  播放入口不混入 / 无网格卡时老行为不变 / 枚举往返 / 七套骨架都在）。
- 回归：`drama_zone_routing` / `zhenguojian_embedded` / `source_registry_idj` /
  `core_drama_content`（36 条）/ `drama_site_grid_mixed` /
  `skeleton_zone_and_koreplay` / `hiker_phase2_client` / `hiker_phase2_browse` 全过。
- `flutter analyze lib`：0 error / 0 warning（398 info，基线 395 + 新文件 3）。

## 6. 未验

- 真机没验：骨架「密排宫格」观感、5 列在 360 宽小屏是否会挤、作品区 36 张的滚动性能。
- 卸载/装回只在测试里验过流程，真机上「卸载后当前站回落」「装回后站表刷新」未实机确认。
- `maccms` 桥只做了代码路径，没有用真实新站跑过（JSON 里现有站都是 `core`）。

## 7. 构建（2026.12.52）

- 产物：`output/鸿蒙番茄-2026.12.52-内置站模块化-作品区-密排骨架-arm64.apk`
  （82,888,294 B / 82.9MB，versionCode 20261252，签名 CN=Hmtomato
  b32c4f7a…a290 与 12.39–12.51 同一把，可直接覆盖装）
- 包内核过：`assets/builtin_sites/modules.json` 233 站在包、
  `GridDenseHomeSkeleton` / `_filmWorksSection` / `splitHikerPicSuffix` /
  `BuiltinSiteModules` 都在 libapp.so。
- **构建环境坑（下次照抄）**：
  ```
  export PATH=<ws>/.toolchain/flutter350/bin:$PATH
  export PUB_CACHE=<ws>/.pubcache_local
  export ANDROID_HOME=<ws>/android-sdk   # local.properties 的 sdk.dir 也要指这里
  export ANDROID_SDK_ROOT=$ANDROID_HOME
  export CHAQUOPY_BUILD_PYTHON=<home>/.local/share/uv/python/cpython-3.11.16-linux-x86_64-gnu/bin/python3.11
  flutter build apk --release --target-platform android-arm64
  ```
  不设 SDK 会去装 NDK 到只读的 /opt/deepbot-toolchain/android-sdk；
  不设 CHAQUOPY_BUILD_PYTHON 会报 "Couldn't find Python 3.11"。

## 8. 未推远端

源码本地已提交（419f0b4），没推 GitHub——推会触发一轮云构建，用户说推再推。

# 2026.12.53（2026-12-08 用户令：删骨架 / 内置站真删 / 简介乱码）

## 1. 新增骨架整套删除，只留自带结构

用户令：「删除所有新增骨架」。做法是**连体系一起拆**，不是关开关：

- 删除 `lib/skeletons/`（9 个文件：大图流 / 泳道流 / 杂志墙 / 竖列清单 /
  Koreplay 大卡片 / 密排宫格 / 部件 / 注册表 / 数据槽）与
  `lib/services/app_skeleton.dart`。
- `home_page.dart`：去掉骨架分支与 `_skeletonData`、分区判路辅助
  （`_ZoneKind` / `_openCurrentZoneSourcePicker` / `_currentZoneSourceLabel`）。
- `settings_page.dart`：去掉「设置 → 外观 → 界面骨架」入口、选择弹窗与落盘。
- `main.dart`：去掉骨架偏好读取、监听与底栏图标模式（`showLabels` 恒真）。
- `site_browse_page.dart`：去掉自定义骨架的顶栏/胶囊条分支。
- 保留**规则自带版式**（`col_type` 的列数与条目级混排）：那属于海阔规则声明
  的 UI，不是 App 骨架，用户之前点名要过。
- 测试：删 `test/skeleton_zone_and_koreplay_test.dart`；`haikuo_detail_works_*`
  只留作品区那组。

## 2. 内置站模块：真删 + 外部安装 / 更新 / 替换

`lib/services/builtin_site_modules.dart` 改写为**文件化存储**：

- 落点：`<应用支持目录>/site_modules/`
  - `bundled.json`：随包清单快照（首启从 `assets/builtin_sites/modules.json`
    复制，之后只读，用于恢复 / 导出）
  - `sites/<id>.json`：一个站一个模块文件
- 装载：首启把快照铺成一个个模块文件（老版本的「已卸载 id」偏好只在这一步
  用一次，用户原来卸掉的站不铺回来）；之后扫目录建表，**坏文件只跳过**。
  用户把 json 丢进 `sites/` 也算外部安装。
- 卸载 = **删文件**（真删、重启不复活）；装回 = 按快照写回文件。
- `installFromText()`：吃单站对象 / `{sites:[…]}` 包 / 数组，同 id 已存在
  = 替换更新（桥、分类、版本以新文件为准）。
- `SourceRegistry.isBuiltinEnabled` 改成只看「模块装没装」，不再另记一份
  关掉名单——装回来立刻可用，不会残留旧标记。
- 新页 `lib/pages/builtin_site_modules_page.dart`：站源管理 → 内置站点模块。
  搜索 + 逐站 安装 / 删除 / 导出 + 「从文件安装」（json/zip）+「全部恢复」。
- `lib/services/builtin_site_module_import.dart`：文件选择、zip 解包、导出
  （单站 .json / 多站 .zip）与系统分享。
- 站点列表长按/批量删除内置站 → 真删模块文件；文案改成「模块文件一并删除，
  可在内置站点模块里装回或从外部导入」。

## 3. 海阔详情简介乱码

`lib/hiker/haikuo_text_clean.dart`（新）+ `haikuo_entities.dart`（实体解码抽出）：

- 还原六种形态：字面量 `\uXXXX` / `\xXX`、整段 URL 编码、整段 base64、
  两层 HTML 实体、HTML/script 标签、GBK 被当 latin1 解的 `¾çÇé`。
- 每一步都先判形态（编码片段要占一半以上、base64 要全是 base64 字符等），
  正常中文简介零改动。
- 整段是 JS 片段（无中文 + 两处以上代码特征 + 长度门槛）→ 简介留空，
  不把脚本当简介铺出来。
- 接入点：`haikuo_site_client._cleanText`（标题/备注/线路）、详情 `rich_text`
  正文走 `cleanHaikuoRichText`；运行页 `haikuo_runtime_html.dart` 同步加
  `fixGarbledText()` / `looksLikeCode()`，`itemTitle`/`itemDesc`/简介正文都过它。

## 4. 验证

- 新增测试：`test/builtin_site_module_store_test.dart`（9 条：铺盘、真删、
  重启不复活、装回、外部安装、同 id 覆盖更新、数组形态、导出、全部恢复、
  外部站单删）、`test/haikuo_text_clean_test.dart`（11 条：六种乱码 + 正常文本
  不误伤 + 代码片段）。
- `flutter analyze lib`：0 error / 0 warning（顺手清掉 `haikuo_export.dart`
  里一条历史 warning）。
- 全量 `flutter test`：见构建记录（基线存量失败项与本轮无关）。

## 5. 未验

- 真机未验：真删后站表刷新、外部 json/zip 安装、简介乱码在具体站点的实际效果。
- 章节「模块文件被外部改坏」只有单测的坏文件跳过逻辑，没有真机文件破坏复现。

## 2026.12.54（未构建）：启动鉴权门 + 海阔 `::` 指令剥壳

### 1. 启动鉴权门（按 AUTH_GUIDE v2 落地）

- `android/.../AuthChannel.kt`（新）：通道 `fqapp/auth`，`packageInfo` 返回
  包名 / 签名证书 SHA-256 / 签名者数量 / 版本；`exit` 立刻
  `finishAndRemoveTask()` + `killProcess`。已在 `MainActivity.configureFlutterEngine` 注册。
- `lib/auth/auth_gate.dart`（新）：启动第一步跑
  (a) 包名自检（`com.hongmeng.fanqie`，不符 → 闪退）
  (b) 拉鉴权帖 `https://t.me/s/hmsjjq`（8s 超时；失败走 24h 缓存；再失败 → 拦住）
  (c) 签名比对（与帖内 64 位 hex 发布钥；不符 → 闪退）
  (d) 状态（拉闸 → 整页「服务已暂停」）
  (e) 解密 `assets/auth/core.bin` 拿启动配置（解不开 → 闪退）
- 密钥三路派生：`sha256(帖签名 | 自身签名 | 三段错位拼合种子)`，再分 enc/mac；
  核心密文 = `ZKA1` + iv + HMAC-SHA256 + AES-256-CBC。
- 种子分片：`lib/auth/auth_seed_a.dart` / `auth_seed_b.dart` / `auth_seed.dart`（C 段）。
- 承重：`_initializeLocalData()` 第一行 `AuthGate.instance.requireBoot()`；
  删掉鉴权调用 → boot 为空 → 本地数据不初始化、主界面起不来。
- `lib/auth/auth_block_page.dart`（新）：拦住时的整页提示（拉闸/鉴权异常），不闪退。
- `tools/gen_auth_core.py`：重新生成 core.bin（换钥时用，参数 = 帖签名 + 包签名）。

签名实测值（apksigner verify --print-certs）：
- 云端发布钥 CN=Hongmeng Tomato：`0e8a277963a0f4955b630c0949dff0bb84c15c9cb55b265331b9eae1e631415b`
- 本地钥 CN=Hmtomato：`b32c4f7af924c3c974fdaa109d7b5b8796907313f0b2c7a0f8f731c10743a290`
- `core.bin` 按**云端**签名生成 → 本地签名包启动即闪退（指南 v2 第 6 条，设计如此）。

测试：`test/auth_gate_test.dart` 15/15（解析 5 + 判定 8 + 核心 2）。

### 2. 海阔 `::区块 {JS}` 指令剥壳（用户 12-08 报：简介/标题显示成代码）

- `lib/hiker/haikuo_directive.dart`（新）：扫 `::标签 {…}`，按括号配对（跳过字符串/
  模板串/正则/注释）剥壳；块内有含中文或 HTML 标签的字符串字面量就取出来当正文。
  纯数字标签（`12::30`）不当指令。
- `looksLikeHaikuoScript`：**含中文也算脚本**——旧判据要求「一个中文都没有」，
  带 `"展开"/"收起"` 常量的规则脚本因此漏出去，正是用户看到的代码墙。
- 接入：`cleanHaikuoRichText` / `cleanHaikuoText`（原生详情页），
  以及运行页 JS `stripDirectiveBlocks` / `looksLikeScriptFragment`（itemTitle/itemDesc/rich_text）。
- 测试：`test/haikuo_directive_test.dart` 8/8；`haikuo_text_clean_test` 11/11。

### 3. 未验 / 待办

- 真机未验（未构建）。
- 频道现状（12-08 01:2x 实测）：`https://t.me/s/hmsjjq` 302 → `t.me/hmsjjq`
  显示的是「Contact @hmsjjq / Send Message」个人联系页，**不是公开频道预览页**，
  预览页 0 条消息。App 目前拉不到鉴权帖 → 会停在「鉴权异常」整页。
  需要：频道设为公开（有 username）并发一条 `🔐鉴权` 帖。

# 2026.12.54 出包（2026-12-08 用户令：包名定「鸿蒙视界」）

## 1. 包名与应用名
- `applicationId`：`com.hongmeng.fanqie` → **`com.hongmeng.shijie`**
- `android:label`：鸿蒙番茄 → **鸿蒙视界**
- `namespace` **保持** `com.hongmeng.fanqie`：Kotlin/Java 包路径、JNI 符号
  （`native/quickjs`、`tempo_jni_bridge.c`）、proguard 规则、`androidTest` 全不动，
  只换安装包身份，不重排源码树。
- 后果（已告知用户）：新包是**新应用**，与旧的 fanqie 并存，应用私有目录
  （收藏 / 站点库 / 演员库 / 导入规则）不继承，要重新导入。

## 2. 鉴权门：从「只认云端钥」改成「两把钥都认」
用户 12-08 口径：「自己读自己识别签名，两个都识别不出来就闪退」。
- `kAuthOfficialPackage = 'com.hongmeng.shijie'`
- `AuthFeed.signatures`：帖里可写 `签名：` / `签名2：` … （上限
  `kAuthMaxSignatures = 4`），自身签名命中**任意一把**即放行；
  两把都不命中 → `tampered` → 闪退。
- 核心双份：`assets/auth/core.bin`（云端钥派生）+ `assets/auth/core_local.bin`
  （本地钥派生，`tools/gen_auth_core.py <local> <local> assets/auth/core_local.bin`
  生成）。`_unlockCore` 按 `kAuthCoreAssets` 逐个尝试，全解不开才算篡改。
- 交叉验证：云端钥解不开 core_local.bin，本地钥解不开 core.bin（单测钉住）。

## 3. 频道鉴权帖
- `hmsjjq/3` 用 bot 编辑成两行签名（云端 + 本地），`状态：正常`。
- 实测预览页解析出 **2 把签名**，与壳内正则 `签名\s*\d?\s*[:：]\s*([0-9a-f]{64})` 对齐。

## 4. 顺手清理
- `lib/main.dart`：`killProcess()`（`Future<Never>`）之后的 `return;` 死代码。
- `lib/hiker/haikuo_site_client.dart`：未使用的 `haikuo_entities.dart` import。

## 5. 验证
- `test/auth_gate_test.dart` **19/19**（新增：双钥放行 / 两把都不中闪退 /
  `签名2：` 解析 / core_local.bin 可解且交叉失败）
- `haikuo_directive_test` 8 + `haikuo_text_clean_test` 11 = **19/19**
- `flutter analyze lib`：**0 error / 0 warning**（390 info，全是
  `material.dart` deprecated 基线）
- APK：`output/鸿蒙视界-2026.12.54-鉴权双钥-arm64.apk`
  82,898,548 B（82.9MB）/ `com.hongmeng.shijie` / 2026.12.54 / 20261254 /
  arm64-v8a / 签名 CN=Hmtomato `b32c4f7a…a290`（与 12.39–12.53 同一把）
  / SHA256 `db6e50ca…b0875`
- 包内核过：`assets/auth/core.bin` 与 `core_local.bin` 各 180B 都在包；
  `libapp.so` 里 `com.hongmeng.shijie`、`core_local.bin`、`auth_feed_cache_v1` 命中；
  旧包名 `com.hongmeng.fanqie` **0 命中**。

## 6. 未验 / 风险
- 真机未验。**首次启动必须能访问 `t.me/s/hmsjjq`**：无缓存 + 拉不到 = 停在
  「鉴权异常」整页（不是闪退）。有 VPN 就没问题。
- 换包名后旧包数据不继承（见 1）。

# 2026.12.55 出包（2026-12-08 用户令：快进别跳太多＋预览帧、书架三分类能打开、影视区站点剥离到插件市场）

## 1. 定步快进 10 s → 5 s，拖动/跳转贴「预览帧」
- `PlayerMenuPreferences.seekStep`（新，默认 5，可选 3/5/10/15/30，落 prefs
  `player_seek_step_seconds`）。播放器控件、听书页、桌面控件、演员库内嵌
  播放器都读这一份；菜单「更多 → 快进步长」可改。
- `video_player_chrome`：`_seekBy(direction)` 按偏好算步长；进度条拖动改成
  `_onSeekBarDragged`，节流 200 ms 实时 seek（画面当场换到目标帧＝预览帧），
  浮层 `seek-preview` 显示「预览 00:00:35 / +5s / 42%」，定步跳转后 900 ms
  自动收起，拖动松手立刻收起。
- 测试：`seek_step_and_preview_test`（4 条）；老用例 `video_player_chrome_test`
  把 prefs 钉回 10 s 保持原断言（并放宽「拖动只有一次 seek」，现在预览+收尾各一次）。

## 2. 书架上小说 / 漫画 / 听书点开能看能听
- 根因：打开形态只按站方第一条集数的地址形态猜，站点把正文/图集藏在 HTML
  页后面时判成 video → 拿视频内核播网页 → 黑屏/打不开。
- 改法：`shelfOpenKindOf(ShelfSection)`（novel→novel、comic→pics、
  audio/music→audio、film→null）→ `openEngineShelfItem(preferKind:)` →
  `openDramaSitePlayback(preferKind:)` → `resolveShelfOpenKind()` 裁决
  （真视频流 m3u8/mp4 仍按视频走，不硬塞阅读器）。
- 正文/图集解析容错：`novelTextOfPlayUrl()`（novel:// 解包 / 裸文本剥标签 /
  裸章节页回空串不再抛异常）、`comicImageUrlsOfPlayUrl()`（pics://、裸图址串、
  章节页回空列表）。目录为空时给一句「这本从站点拉回来是空目录，换一个源再试」。
- 测试：`shelf_open_kind_test`（12 条）。

## 3. 影视区站点剥离到插件市场
- 随包 `assets/builtin_sites/modules.json`：233 → **68 站**。剥离判据与 App
  一致（`shortDramaSiteIds` / zone=short / 名字含短剧·漫剧 → 留；其余归影视区）。
  165 个影视站的模块定义移到 `film_sites_moved.json`（同时作为升级清理名单）。
- 一次性迁移 `_stripFilmSitesOnce`：从老版本升上来时重铺 bundled.json，并删掉
  之前铺出来的影视站模块文件（prefs `builtin_sites_film_strip_v1` 只做一次）。
- 站点库里 `type=video` 的影视站：对账时跳过，直到 `film_sites_unlocked_v1`
  置真（`SourceRegistry.setFilmSitesUnlocked`）。短剧 drama / 小说 / 漫画 /
  听书四区不受影响。影视区空态直接指路插件市场。
- 市场端新增 `sitemod` 格式：`MarketPluginEntry.isSiteModule` + `installable`，
  `_installSiteModuleBytes()` 解 zip（sites.json→`BuiltinSiteModules.installFromText`，
  可选 site_library.sql.gz→应用目录），装完自动解锁并立刻对账。
- 插件包已上传：`fanren-apk-plugins` 仓库 `packages/film-sites-sitemod-1.0.2.zip`
  （165 站，2.7KB，sha256 `1711b72b…c616`），index.json 新增
  `com.fanren.plugin.sitemod.filmsites`（类别影视、可安装）。
- 测试：`film_sites_strip_test`（2 条）、`market_sitemod_test`（3 条）；
  `builtin_sites_and_cover_headers_test` 断言改 68/165；依赖随包真库资产的
  设备态/性能用例在资产不在时整组 skip（`test/support/stripped_site_library.dart`）。

## 4. 出包
- 本地：`com.hongmeng.shijie` / 2026.12.55 / 20261255 / arm64 / 82.9MB /
  签名 CN=Hmtomato `b32c4f7a…a290` / SHA256 `407fc9b7…b540`
- 云端（tag `v2026.12.55` → Release）：同版本 / 83.0MB / 签名 CN=Hongmeng Tomato
  `0e8a2779…415b` / SHA256 `0372b5ee…44ed9`；包内核过 sitemod、
  film_sites_unlocked_v1、seek-preview、shelfOpenKindOf、新包名。

## 5. 未验
- 真机未验：拖动预览帧在手感上是否够跟手（200 ms 节流）、影视区空态提示、
  市场装「影视站点合集」后站点是否立刻回来（只有单测覆盖对账口径）。

## 2026.12.58（2026-12-08 用户令三件 + 爬虫修复）
- 站点库弹窗（`lib/widgets/site_grid_dialog.dart`）：标题「切换站点」→「选择站点」
  （会被读成"已进入切换模式"），标题旁灰字「共 N 站」；`key: site-grid-title`
  / `site-grid-count`。
- 一键检测按钮：静止态 30×30 小图标（18px `Icons.troubleshoot`，cyan），
  运行态换成「检测中 X/Y」+ 12px spinner；不再只显示光秃秃的 `18/396`。
- whos 整站爬取取页：`lib/actress/whos_webview_fetch.dart` / `lib/services/web_page_fetch.dart`
  多通道（CF 专用页 → WebView cookie 复用 → 隐藏窗口 → 直连）逐级降级，
  502/挑战页/空页都算失败换下一条；冷却与「第 N 次没取到」中文短句，
  不带服务名/英文原文。
- 「选择站点」也支持爬取：弹窗新增 `onCrawlSite` 回调；非内置区站长按出菜单，
  第一项「爬取数据」→ 关弹窗、把目标站写进 `WhosCrawlSettings` 并进数据库管理页
  直接开爬取窗口（`lib/actress/whos_crawl_launcher.dart`）。内置站长按行为不变。
- 测试：新增 `test/site_grid_dialog_crawl_entry_test.dart`（3 条）；`site_grid_dialog_test`
  的「隐藏内置站」断言跟到现在的「卸载内置站点」文案。
- 既有失败（与本版改动无关，基线同样）：`site_grid_batch_test` 批量/插件区海阔站
  两条（后者 260s 不返回）、`video_zone_site_entries_test`「修为不到时成人站不列出」
  （jar 成人站漏出门禁，待查）、`home_film_tab_test` 点影视 tab 与
  `xiuxian_topbar_preview_test` 的 pumpAndSettle 超时（影视区有常驻动画/加载态）。

## 2026.12.59（用户令：把 tvbox-silicon 的「详情页剧集带图」整进来）
- 参照物：`jo32/tvbox-silicon`（**开源 Swift 源码**，不是逆向；用户明确说"有源码就不用了"）。
  读了 `App/TMDBViews.swift:1154 TMDBEpisodeTile`、`App/PlayerEpisodes.swift:48 PlayerEpisodesSheet`
  ——它的做法是每集一张 TMDB 剧照（季/集 `still_path`），没剧照的集拿剧照池按集号轮流，
  再没有就画集号大字；当前集描边环，长剧分页。
- 我们落地（只影视区，短剧/小说/漫画/听书不动）：
  - `lib/models/media_item.dart`：`Chapter.pic` 新增（`pic`/`pic_url`/`picUrl`/`img`/`image`/
    `picture`/`thumbnail` 多拼写，`_firstString`），目录行里带的集图不再丢。
  - `lib/widgets/series_detail/series_detail_episode_stills.dart`（新）：`EpisodeStillResolver`
    三档图源（集自带图 → 刮削剧照 → 本片剧照池/封面按集号轮流，去重、池空返回空串）+
    `EpisodeStillTile`（16:9 图、集号胶囊、当前集双描边环、已看/不可播副行）+
    `EpisodeStillGrid`（自适应 2–4 列，min 卡宽 150，行高按图高+两行字算死）。
  - `series_detail_episodes.dart`：`stillResolver` 参数；`_stillMode` 三条件（开关开、
    有解析器、至少一集有图）；剧照模式一段先给 12 格（文字格仍是 24）；瓦片沿用旧 key
    `series-episode-<i>`，点选集语义不变。
  - `series_detail_page.dart`：`_episodeStillResolver`（影视区才给）+ `_lookUpEpisodeStills`
    （**只在配了 TMDB key 时**刮：没 key 时公开源只有整剧主图、没有每集剧照，查了纯白等
    超时；集号 `第3集`/`EP03`/裸 `03` → `_episodeNumber`，季号取剧名「第X季」；按
    「剧名|集数」只查一次）。剧照池取现有 `_effectiveStills()`，封面取 `_effectiveCover()`。
  - `lib/services/episode_still_preferences.dart`（新，默认开）+ 设置→外观「选集剧照」开关
    + `main.dart` 启动加载。
- 测试：新增 `test/series_detail_episode_stills_test.dart` 8 条（三档优先级/池轮流与去重/
  无图不切版式/`Chapter.fromRaw` 读 pic/网格点选/开关开关/无解析器保持文字格）全过。
  `flutter analyze lib`：0 error / 0 warning（395 info，基线 395）。
- 既有失败（**基线同样挂，与本版无关**，已用 `git stash` 对照）：`series_detail_film_test`
  三条（含"选集点按走注入的取流"：进页自动播在测试环境没起，基线与改后行为一致）、
  `series_detail_test` cast 两条。

## 2026.12.60（用户令三件：选集剧照重复 / 猫源接口 / ArcaneTV 17.6 核对）

### 1. 修「选集剧照每集都一样」（用户截图《妈》）
- 根因：12.59 的三档图源里第三档把**封面**也算进轮流池，本片剧照为空的剧
  → 每一集都是同一张海报（截图里 8 格全是那张群像）。
- `lib/widgets/series_detail/series_detail_episode_stills.dart`：
  - 新增 `_rotationPool`：只取本片剧照、去重、**至少 2 张才轮**；封面永不参与轮转。
  - 新增 `distinctImageCount`；`hasAnyImage` 从「有池就切」改成**不同图 ≥ 2 才切**。
  - 只有 1 张（典型只有封面）→ 退回集名小格（带集号），不再拿一张图刷满。
- 测试：`test/series_detail_episode_stills_test.dart` 10 条全过（改写 2 条、新增 2 条：
  只有封面不切版式 / 两集各带自己图算两张）。

### 2. js 接口扩到「猫源这种链接」
- 新增 `lib/services/js_spider_package.dart`（纯 Dart）：
  - `resolveJsInterfaceTarget`：`…/index.js.md5` → 同目录 `.js`；`…/index.js`；
    目录/裸域名补 `index.js`；`config.json` 走 TVBox 配置；`.zip` 走包。
  - `parseMd5File` / `verifyJsMd5`：`.md5` 里带文件名也认，对不上**拒绝安装**。
  - `analyzeJsSpider`：认 classic / catvodServer（`meta` + `api(app)` + `app.post`）/
    websiteBundle；`extractJsSpiderSites` 抽 `meta` 列表。
  - `decodeJsStringLiteral`：站名 `'\u300C\u76D8\u300D…'` 还原成「盘」…
  - `extractJsInterfaceFromArchive`：zip 里挑 `index.js`，带出 `.md5` 与 `index.config.js`。
- 新增 `lib/services/js_interface_install.dart`：`installJsInterface()` 下载 + 校验 +
  按 `meta.key` **一站一条**注册（`ContentType.video` 默认），md5 失败抛中文原因。
- 新增 `lib/services/js_catvod_runtime.dart`：路由型接口运行层——QuickJS 里垫
  Buffer（含 base64url）/ URL / TextDecoder / process / window / document / require 白名单，
  再用内存路由表把 `app.post('/homeVod')` 这类注册收起来按需调。
  垫不出的（`node:crypto` 真加解密、`cheerio` DOM 选择器）**抛中文错误**，不静默回空。
- `JsSiteContentClient` 增加 `siteKey` / `form`：路由型走 `/init` `/home` `/category`
  `/search` `/detail` `/play`；经典蜘蛛路径完全不变。
- UI：站源管理 → 导入蜘蛛 → JS 项现在填**接口地址**即可（也可照旧粘源码）。
- 真实包验证（用户发的彩豆猫源 `index.js` 9.7M）：识别为「路由型 js 接口 · 68 个站」，
  站名解码正常（「盘」多多 / 「设」配置 / 网页入口…）；该包依赖 node:crypto + cheerio
  + Buffer + DOM，导入时会在条目详情里如实标「当前引擎跑不全」。

### 3. ArcaneTV 17.6（v17.6，arm32/arm64 + 两个 .dm profile 包）核对
- 拆包：`classes.dex` ×3、`assets/node`、`assets/nt-js`、`assets/danmaku-previews`、
  `libnode.so` / `libnt_node.so` / `libquickjs-android-wrapper.so` / `libpython3.10.so`
  —— 它是 TVBox(Kotlin) + node + quickjs + python 的 fork，跟本工程不是同一套代码。
- 更新日志四条在包内的落点（字符串表 18.7 万条实查）：
  - 详情页胶囊/间距：`胶囊` 字符串在；详情页四态文案在（当前/预览/播放中/焦点相关）。
  - 弹幕多季匹配：季号解析正则齐（`第X季` / `Season N` / `S01E02` / `九季`），
    `DanmakuLoader` / `DanmakuSourceLoader` / `DanmakuSegmentLoader` / `DanmakuLoadTask`
    类都在。
  - 「严格」过滤：字符串 1 条（搜索结果页开关）。
  - 文件名+关键词并发竞速：能看到 `fileName` / `season` / `episode` 字段与多路加载类，
    但**竞速算法要看 Kotlin 实现**，本机没有 jadx，不做逐行确证——不编。
- 结论：日志四条都有真实落点，没有「日志写了代码没有」的迹象；但它不能"同步"过来
  （不同语言/不同播放栈）。可搬的是两个思路：多季弹幕季号隔离、文件名+关键词并发竞速
  —— 本壳弹幕链路（`playlet_danmaku_loader` + `hongguo_danmaku`）目前都没有，留作下一版。

### 4. 验证
- `flutter analyze`（全项目）：0 error / 0 warning。
- 新增/改写测试：剧照 10 条、接口 18 条全过；`engine_site_content_test`（含 JS 客户端
  本地代理）与 `book_source_import_test` 全过。
- 未验：真机上「换站名/导入 68 站」的实际加载、路由型接口在 QuickJS 上的真实跑通
  （本机无 QuickJS 桥，单测只覆盖到驱动脚本组装与解析）。

## 2026.12.61（用户插话两条：首页随机推荐 / 站点列表自动定位）

### 1. 首页「随机推荐」混淆轨道（成人站 + 随机站）
- 新增 `lib/widgets/home_shuffle_rail.dart`：
  - `HomeShuffleFilmRail`（sliver）：横滑轨道，卡片 3:4 封面 + 两行标题，
    **不显示来源站名**（用户要的"混淆"），空数据整块不占位。
  - `loadShuffleFilmItems()`：候选 = 已启用且 `contentType ∈ {video, mixed}` 的导入站；
    成人站（`isAdult` / 🔞 前缀）随机挑 ≤2 个，普通站随机挑 3 个；每站取首个
    非 author 分类第一页（≤8 条），汇总后整批 `shuffle`，按标题去重，取前 N 条。
  - 条目 `source = 'engine:<siteId>'` → 主页 `_openItem` 走 `openDramaSiteItem`，
    **站内详情 → 播放器，不跳外部站点**。
- 接入：`lib/pages/home_page.dart` 推荐页（tabIndex 0）在轮播之后、影视区之前。
- 测试：`test/home_shuffle_and_site_autofocus_test.dart` 2 条（出卡 + 点卡回调、空数据不占位）。

### 2. 站点列表每次打开定位到选中站
- `lib/widgets/site_grid_dialog.dart`：新增 `_focusTarget => widget.focusSiteId ?? widget.selectedId`，
  initState 里若选中站在别的区先切区，再 postFrame + 350ms + 900ms 三次
  `ensureVisible`（缩图/检测结果回来会重排）；补滚用**可取消 Timer**，
  dispose 统一 cancel（裸 Future.delayed 会让测试报 "Timer is still pending"）。
- 测试：同上文件 2 条（只给 selectedId 也会切区并定位、显式 focusSiteId 优先）。

## 2026.12.62（用户插话：选集预览要「按剧集不一样」/ 推云构建走发布页）

### 1. 选集预览改成「每一集自己的画面」（原生截帧）
背景：12.61 为了修「每集预览都一样」把封面轮转砍了，结果站不给每集图的剧
（用户截图的《妈》114 集）整排退成数字格——用户当场追问「剧集预览呢」，并明说
**要按剧集不一样的预览**。所以这版补的是第四档图源：真实截帧。

- 新增原生通道 `fqapp/episode_still`（`EpisodeStillPlugin.kt`）：
  `capture(url, headers, atMs, maxWidth)` → 用系统 `MediaMetadataRetriever` 开流、
  在片头 1/12 处（钳 1–20 秒）截一帧，缩到 360 宽压 JPEG 回字节；取不到回 null
  不抛错；固定 2 线程池，`supported` 自报能力（API ≥ 9）。
- 新增 `lib/services/episode_frame_capture.dart`：
  进程内去重 + `sha1(站|剧|集).jpg` 落盘缓存（应用缓存目录 `episode_frames/`）、
  并发闸 2、单集 30 秒超时、失败冷却 10 分钟、平台不支持整条链路关闭；
  `cachedPath()` 供 build 同步查。
- `EpisodeStillResolver`：新增 `frameFiles`（集下标 → 本地文件）与 `captureEnabled`。
  优先级改为 **集自带图 > 本地截帧 > 刮削剧照 > 剧照池**（截帧一定属于这一集，
  比按集号猜的剧照准）；`hasAnyImage` 在能截帧时恒真，版式先撑起来等图落位。
- `EpisodeStillTile._picture`：本地路径（非 http）走 `Image.file`，读不出来退集号格。
- `SeriesDetailEpisodes`：新增 `onNeedStills(indices)`，剧照版式下 postFrame 回调
  当前显示的下标（一段 12 格，不一次开 20 路流）。
- `SeriesDetailPage`：`_probeFrameCapture()` 探一次原生能力；`_requestFrameStills()`
  只给「影视区 + 有取流口 + 本机支持 + 该格还没有图」的格子排队（单次 ≤16 格，
  已排过不重排）；`_captureFrameStill()` 走 `widget.contentLoader(itemId,'video')`
  → `EpisodeSource.fromResponse` → 截帧 → setState 换掉那一格。失败只让这一格
  保持集号，不弹提示不挡选集。
- 代价照实：**每格要开一次流取片头一帧**（缓存后不再重复）；加密流/需特殊头的
  源可能截不到，那种仍是集号格。开关沿用「设置 → 外观 → 选集剧照」。

### 2. 云端 dart-gate 的 Analyze 红灯（12.61 遗留，本轮修掉）
上一轮留下 3 条 **warning**（CI 只 `--no-fatal-infos`，warning 仍致命）：
- `lib/services/js_spider_package.dart`：archive 4 的 `content` 静态类型已是
  `Uint8List`，`if (content is! List<int>) continue;` 被判成 dead_code +
  unnecessary_type_check → 删掉这层判断。
- `lib/widgets/home_shuffle_rail.dart`：多余的 `home/home_design.dart` 导入 → 删。

### 3. 验证
- `flutter analyze`（全项目）：**0 error / 0 warning**（870 info，基线 869）。
- 新增测试 11 条全过：
  - `test/episode_frame_capture_test.dart` 6 条（不支持、命中缓存不再开流、
    并发同集只开一次、失败冷却、空地址、并发闸峰值 ≤2）。
  - `test/series_detail_episode_frames_test.dart` 5 条（四级优先级、能截帧时
    版式撑起、只有封面仍不轮转、网格回调下标 ≤12、关开关回集名格且不排截帧）。
- 回归：`series_detail_episode_stills_test` / `series_detail_episodes_quality_test`
  全过；`series_detail_page_test` 有 2 条「剧评区折叠/滑动」挂——**stash 到 12.61
  基线上一样挂**，既有问题，不是这轮引入的。
- 云端：dart-gate 的 Analyze 这轮应转绿；Test 那一步仍有存量失败（预览类测试写固定
  目录、缺平台通道 mock、遗留定时器），apk 与 tag Release 不受它阻塞。
- 未验：真机截帧成功率（HLS/加密源差异大），需要用户在影视区实地看一排选集。

## 2026.12.63（用户令「不行要修复」：选集整排仍是数字格）

### 1. 根因：系统解码器直连 m3u8 截不出帧
12.62 的截帧只有一条路——`MediaMetadataRetriever.setDataSource(url, headers)`
直连这一集的播放地址，截一帧。该类站在**全是 m3u8（HLS）**，系统的
`getFrameAtTime` 对 HLS 基本靠不住（厂商内核差异大，多数机型直接回 null），
再叠上分片可能要 Referer、可能是 AES-128 加密，于是**每一格都回 null**，
版式对了、图全没有 → 用户看到的整排大号数字。

### 2. 修法：Dart 侧先把「一个分片」拉下来，再让原生解本地文件
- 新增 `lib/services/episode_frame_hls.dart`（`EpisodeHlsSample`）：
  用 App 自己的 `HttpClient`（带浏览器 UA + 站方 headers）拉清单 →
  多码率主清单往下钻一层 → 挑**第 2 个分片**（避片头广告位，退第 1 / 末段）→
  `AES-128` 在 Dart 里解（`pointycastle`，IV 缺省按序列号推）→
  fMP4 连 `#EXT-X-MAP` 的 init 段拼一起、TS 直接落盘 →
  交原生按**本地文件**截一帧。`SAMPLE-AES`/真 DRM 解不了就如实回 null，
  交给下面两条腿。单片 12MB、清单 2MB、单请求 15 秒，全吞错不抛 UI。
- `lib/services/episode_frame_capture.dart`：`capture()` 增 `originalUrl`
  （代理映射前的真源，HLS 采样要的是它，不是本地代理地址）；
  `_run()` 改成**三条腿依次上**：① HLS 采样→本地文件截帧 ② 原生直连上游
  地址 ③ 原生直连本地代理地址。失败冷却 10 分钟 → **3 分钟**。
- `EpisodeStillPlugin.kt`：本地路径走 `setDataSource(path)`（不再塞进带
  headers 的重载）；同一根流按 `atMs → 0 → 2s → 0.5s → 6s`（远端再加
  时长 1/12、1/2）多个时间点依次试，`OPTION_CLOSEST` 失败退
  `OPTION_CLOSEST_SYNC`；异常一律回 null 不抛。
- `series_detail_page.dart`：`_frameTried`（排过就永久不再排）改成
  `_frameTriedAt` + 1 分钟冷却——一次网络抖动不再等于这一页永远数字格，
  滑走再滑回来会重排；服务层另有 3 分钟冷却兜着，不会打满。

### 3. 顺手：海阔规则分享「还是长口令」
- `haikuo_cloud6.dart`：云剪贴板 6 上传原来**固定 30 秒超时、失败即回落
  长口令**。实测该服务端传大规则很慢（100KB 约 30 秒），一条带大 JS 的
  规则必然超时。改成按体积给超时（30–150 秒），网络层/5xx/超时重试 3 次
  （业务错误不重试），`HaikuoFormatException` 加 `retryable` 标记。

### 4. 验证
- 新增 `test/episode_frame_hls_test.dart` 11 条（主清单下钻、第 2 段优选、
  AES-128 解密、fMP4 拼 init、SAMPLE-AES 放弃、非 m3u8 回 null、
  Range 取段、清单/分片超限、相对 URI 解析）——全过。
- `episode_frame_capture_test.dart` 6 条、`series_detail_episode_frames_test.dart`
  5 条：全过（`_run` 重写后回填）。
- `flutter analyze`：0 error / 0 warning（本地）。
- 存量失败（与本轮无关，stash 到 HEAD 复现）：`log_viewer_page_test` 设置页
  日志入口、全量 `flutter test` 里 300+ 条预览/通道类失败（CI 用
  `--concurrency=4`，本地默认并发跑不动，非本轮引入）。
- 未验：真机整排选集。HLS 采样这条能否覆盖用户那个站，要他在影视区实地看。

## 2026.12.64（用户令「保持新拉下来那个源码那种，然后一起修复完，本地和云构建」）

### 1. 选集预览：版式仍照 tvbox-silicon 源码那套（16:9 剧照瓦片），只换取图通道
- 版式、三档优先级、开关（设置→外观→选集剧照）一字不动，仍是源码里的
  `TMDBEpisodeTile` 形态：集号胶囊 + 当前集双描边 + 自适应 2–4 列。
- 12.63 的 HLS 采样通道（拉一段分片→本地解→原生按本地文件截帧）保留并跑过测试，
  这是「整排数字格」的正解，不是把版式退回数字。

### 2. 分享短码：实测上传通道通
- 直连实测 `POST https://pasteme.tyrantg.com/api/create` → `return_code: 0`，
  返回短码 + 密码，云剪贴板 6 可用（不是接线问题）。
- 12.63 的按体积给超时（30–150 秒）+ 传输层重试 3 次保留：大规则才传得完，
  传不通仍按设计回落长口令（能导，不空手）。

### 3. 一键爬取 whos 女优库：按用户七条落四项
- **首部日志**：第一个分类的第一部作品取到就打印
  `首部：分类「X」第一部《Y》`，只打一次。
- **调影视站点列表的蜘蛛**：`_resolveSpiderClient` —— 先走登记表；拿不到时
  按 id 到随包站点模块库按需装回（`BuiltinSiteModules.install` +
  `SourceRegistry.installBuiltinSite`）再重试；两步都不成才中文拦下，绝不裸抓。
- **Python 依赖自检**：目标站是 py 蜘蛛时，用与插件市场同一个运行时
  （`PyBridge.status` / `PyBridge.validate`）跑一次导入自检；缺模块就点名拦下
  （依赖是打包时随包编进去的，运行时 pip 装不了），不再「装成能跑的样子」。
- **四字段 + 活链接**：`WhosVideoRecord.detailUrl`（站方详情接口给了才记，没给记空串）
  写进 videos 表新列 `detail_url`（老库 `ALTER TABLE ADD COLUMN`，不重建不迁移）；
  写入前对播放地址做轻量探活（Range 取前 2KB，m3u8 要真拿到 `#EXTM3U`/`#EXTINF`），
  死链丢弃并计数，收尾打一行汇总，不逐条刷屏。
- 界面未动：XP 弹窗、按钮、进度条、日志区一字未改。

### 4. 未做（如实记）
- 「爬到的作品上首页」未做：首页目前没有女优库区块，新增一条 rail 要动首页布局
  与首页测试，本版没碰（避免把首页改坏）。已在报告里向用户说明，等其点头再开一轮。
- 运行时 pip 安装依赖不可行（Chaquopy 依赖是编译期打进 APK 的），改为自检+点名拦下。

### 5. 验证
- `flutter analyze lib`：0 error / 0 warning（397 info，基线 395 + 2 条新代码 info）。
- 新增 `test/whos_spider_detail_url_test.dart` 2 条（记录层往返、老库补列+四字段落库）全过。
- 回归：`whos_crawl_engine/fix/realtime_save/background` 21 条全过；
  `episode_frame_hls` 11 + `episode_frame_capture` 6 + `series_detail_episode_frames` 5 +
  `haikuo_export` 全过。

## 2026.12.65（用户令「还是按照 12.59 版本的剧集预览兜底吧」）

### 只回滚选集预览一条，其它全留
- 选集图源回到 12.59 三档：① 集自带 `pic` ② TMDB 刮削剧照 `tmdbStills[集下标]`
  ③ 本片剧照池 `[...seriesStills, seriesCover]` 去重后按集号轮（封面参与轮转）。
- `EpisodeStillResolver` 去掉 `distinctImageCount` / `_rotationPool`，`hasAnyImage`
  恢复为 `tmdbStills.isNotEmpty || pool.isNotEmpty || 任一集有 pic`。
- 12.63/12.64 的 HLS 采样 + 原生截帧整条链路摘掉：删 `lib/services/episode_frame_capture.dart`、
  `lib/services/episode_frame_hls.dart`、`android/.../EpisodeStillPlugin.kt` 及注册、
  `onNeedStills`/`frameFiles`/`captureEnabled`/`_probeFrameCapture` 等 7 处钩子，
  连带 3 个测试文件（frame_capture / frame_hls / episode_frames）。
- 保留：`episode_still_preferences.dart`（设置→外观→选集剧照开关）、12.63/12.64 的爬虫七条
  （首部日志 / 蜘蛛按需装回 / Python 依赖自检 / detail_url 四字段+探活）、分享短码超时与重试。

### 验证
- `flutter analyze lib`：0 error / 0 warning（398 info，全是既有 deprecated 基线）。
- `test/series_detail_episode_stills_test.dart`：10 条全过（断言改成 12.59 口径：封面参与轮转、
  单张封面也切剧照版式、两集各带图各显示各的）。
- 详情页回归 6 个文件：7 条失败，**与改动前基线逐条一致**（`git stash` 对照跑过），
  不是本版引入：film_test 的演员行/选集取流/预览 pumpAndSettle、page_test 剧评区滑动等
  （历史既有，属宿主接口与本地化环境问题）。

### 产物
- 本地出包 `output/hmtomato-2026.12.65-release.apk`，82.8MB，arm64-v8a，
  包名 com.hongmeng.shijie，versionCode 20261265，签名 SHA-256 b32c4f7a…a290（与原签名一致）。
- 云端（GitHub workflow/tag）本轮未推，按要求不在本机 push。

## 2026.12.144（202612144）短剧不能播放修复
- **根因（真网实测，不是猜）**：短剧取流门 `multi_video_model/video_model` 对旧签名回 **200 空包**。
  用真网探针跑同一段 Rust：`FIELD21=369` → 拿到 `video_url` + 1080P/720P/540P/480P/360P 五档直链（CDN 206）；
  改回 `FIELD21=377`（旧核的值）→ 立刻 `video 取流失败（200 空体）`。即：**核里的签名参数过期＝短剧播不了**。
- **为什么旧核混进来**：`android/app/src/main/jniLibs/*/libfqapi_core.so` 是 `prebuilt/core` 里 2026.12.20 那份
  （field21=377/匿名门 312+flags 4480…，早已被服务端拉黑）。CI 每次当场编 Rust 没问题，但**不走 Rust 的本地打包
  （scripts/stage_core.sh 铺 prebuilt）会把这套旧核装进包**，于是那几版 APK 短剧一律取流失败。
- **修了什么**
  1. 用 `scripts/build_rust_backend.sh` 现编三 ABI（arm64/armv7/x86_64），产物铺进 jniLibs 与 `prebuilt/core`，
     新核版本 `2026.12.144`：field21=369、匿名门 flags 全零、单门预算切片、身份轮换后同单重试匿名门。
  2. `prebuilt/core/manifest.json` 只留 2026.12.144，去掉会复现空包的 2026.12.20 条目（换核市场不再能把人切回坏核）；
     `prebuilt/core/SHA256SUMS.txt` 同步三份摘要。
  3. 版本 2026.12.144+202612144。
- **验证**：`flutter analyze` 0 error（库代码）；`flutter test` hongguo_fallback / core_market_parse /
  episode_source_cache 共 41 条全过；真网探针（369）取到播放地址且 CDN 206；旧参数（377）复现空体。
  真机未验（本机没有设备）：装上点一集短剧看是否出画面。
- **注意**：手机里如果之前从市场导入过旧核，装上后要先「插件市场 → 内核 → 换回内置核心」再重启，否则用的还是旧签名核。
