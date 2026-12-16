# TG 鉴权 Worker

唯一鉴权（2026-12-12 用户连令定版）：原签名鉴权链（仓库
`auth/feed.txt` 验签 → CF `hmauth.ystv.top` → 24h 缓存）已整项
移除。用户私聊机器人 @minsaav_bot 要一次性注册 ID（在皇帝频道
-1004456248152 内才发），回软件填 ID 绑定；未验证软件 2 分钟
退出，退群锁死。

已部署：`https://tgauth.ystv.top`，机器人已是频道管理员，
`getChatMember` 真验通。**CF 账户 Workers 免费额度满时接口回
429/1027**，额度重置或升级付费后恢复，代码照常部署。

## 机器人面板（按钮面板 + Mini App 并存）

- **按钮面板**：`/start` 欢迎语 + 内联按钮（要注册 ID / 查绑定
  状态 / 打开鸿蒙视界面板 / 使用说明 / 进频道），callback_query
  走 webhook。私聊任意消息也直接发注册 ID（查在群后）。
- **Mini App 面板**：Worker 托管 `GET /panel`（鸿蒙视界面板），
  三页签——我的绑定（TG ID/在群状态/在群状态/鉴权状态/注册 ID/
  绑定说明）、站点大厅（分区清单/接口状态/线路测速）、软件下载
  （最新版动态读 GitHub Release，版本号与 SHA-256 同显）。
  `initData` 在 Worker 侧 HMAC 验签防伪，BOT_TOKEN 只在 secret。
- **软件下载动态口径**：Worker 调 GitHub API 读
  `hoyittvggfh45/wanyuan-tongguan` 最新 Release（KV 缓存 10 分钟
  防限流），不写死版本。以后每版照常发 Release（APK + .sha256），
  面板自动变最新，用户在面板找下载；发布流程不用改面板。

## 部署侧要执行（主批）

改版部署后补两条 Bot API 设置（Token 只在部署侧，不进仓）：

```bash
# 1. 命令菜单 setMyCommands
curl "https://api.telegram.org/bot<TOKEN>/setMyCommands" \
  -H 'content-type: application/json' \
  -d '{"commands":[
    {"command":"menu","description":"群菜单·打开面板/注册/签到"},
    {"command":"start","description":"主菜单·要注册ID"},
    {"command":"checkin","description":"签到保活"},
    {"command":"panel","description":"打开面板"},
    {"command":"mydev","description":"我的设备"},
    {"command":"status","description":"鉴权状态"},
    {"command":"download","description":"软件下载"},
    {"command":"feedback","description":"反馈问题·收bug"},{"command":"help","description":"使用帮助"}]}'

# 2. 菜单按钮打开 Mini App 面板 setChatMenuButton
curl "https://api.telegram.org/bot<TOKEN>/setChatMenuButton" \
  -H 'content-type: application/json' \
  -d '{"menu_button":{"type":"web_app","text":"鸿蒙视界面板",
       "web_app":{"url":"https://tgauth.ystv.top/panel"}}}'

# webhook 若未设（已设则跳过）：secret_token 与 WEBHOOK_SECRET 一致
curl "https://api.telegram.org/bot<TOKEN>/setWebhook" \
  -d url=https://tgauth.ystv.top/bot \
  -d secret_token=<WEBHOOK_SECRET>
```

部署：`cd tools/tg_auth_worker && wrangler deploy`（KV id 已填
wrangler.toml；secrets 已在部署侧，改版不用重设）。

## 接口

| 接口 | 说明 |
|---|---|
| `POST /bind/claim` `{device_id, reg_id}` | 校验注册 ID → 绑 device↔tg → 回凭证+密钥 |
| `POST /check` `{device_id}` | 查在群续期凭证+密钥 |
| `POST /bot` | Telegram webhook（消息 + callback_query） |
| `GET /panel` | Mini App 面板页 |
| `POST /api/panel` `{initData}` | 面板数据（验签后） |
| `POST /api/reg` `{initData}` | 面板内要注册 ID |
| `GET /api/ping` | 线路测速探针 |

旧 `/bind/start` 发码 + `/bind/poll` 轮询已下线。

## 安全口径

- 注册 ID 10 位、一次性、10 分钟过期、每人同时只留一个；
  不在群不发 ID，claim 时不在群不消费 ID。
- 一号一设备：新绑顶旧绑，防账号共享。
- 凭证 ECDSA P-256 签名、24h 过期、绑 device_id、带密钥指纹
  `key_fp` 与下发密钥对账；无有效凭证软件 2 分钟退出，断网不宽限。
- initData HMAC 验签 + auth_date 24h 新鲜度；webhook secret 头校验。
- Token/密钥/私钥只在 Worker secret，不进仓不进包；公钥进 App
  （`lib/auth/tg_auth_config.dart`，同时参与核心三路派生）。

## 内置源真加密（.bin）本批未切

当前随包内置源仍是明文资产，壳侧是装载门 + 2 分钟退出硬门。
接口 429 期间切 .bin 会让额度恢复前全员锁死（连已绑定用户也
拿不到密钥解清单），故本批不切；额度恢复、真机验通 claim 全链
后再切：用 `encrypt_builtin.mjs` 把内置源清单加密成 `.bin` 随包，
明文资产下线，壳侧 `TgGroupAuth.decryptBuiltinBlob` 已备齐。

## 云端自动化观影（MoviePilot 改 CF 版，2026-12-14）

原版 MoviePilot 是 Docker 长驻程序（qBittorrent 下载、本地转移/
做种/辅种、Emby 刮削入库），CF Worker 跑不了这些，不假装能跑。
改成能在 CF 部署运行的云端版，与鉴权同一 Worker、同一 KV：

- 面板「自动化观影」页：搜索资源、订阅追更、贴磁力建离线任务、
  订阅/任务管理，免填服务器（initData 验签+查鸿蒙群）。
- `POST /api/mp` 搜索聚合/订阅/任务；搜索源由部署侧 env
  `MP_SEARCH_SOURCES`（JSON `[{name,url}]`，url 里 `{q}` 换关键词）
  配置，服务端抓取解析磁力链。没配源明示未配、不编结果。
- CF cron（wrangler `[triggers]` 每 6 小时）查订阅新资源，
  自动建离线任务并 TG 私发通知本人。
- `POST /api/mp-tasks` 壳带绑定凭证拉待离线任务、回报状态；
  下载落用户已登录的 115/PikPak 离线（网盘凭证只在手机里，
  服务器不存），刮削走软件网盘刮削、入库通知发鸿蒙群（已通）。
- 部署：`cd tools/tg_auth_worker && wrangler deploy`，KV 绑定
  `TG_AUTH` 已在 wrangler.toml；CF 独立运行不要设 `PROXY_TO`
  （设了请求代理去 Vercel、cron 与存储分叉）。Vercel 同步部署
  只是兜底（同代码，cron 只在 CF 跑）。

## 个人版分发（2026-12-16 用户令）

照录屏个人版：机器人「软件下载」/面板「下载个人版」→ 查在鸿蒙群
→ 同意须知 → 服务端签个人令牌 → `GET /dl/pkg?t=` 把令牌注入
基础 APK 的 Signing Block 自定义对（ID `0x48534A51`，Walle 同理，
正式签名不失效不用重签）流式下发 → 壳首启读标识
`POST /bind/claim-package` 自动绑设备免输入。一号一设备不变：
已绑他机明示 `already_bound`，换设备走机器人二次确认后重下；
令牌一次性 nonce（`pkgdone:` 回执，同机重放幂等、他机明示已用），
包内令牌 30 天、下载链接 2 小时，claim 时仍查在群，退群失效。

基础包：每版构建成功 CI 上传频道 https://t.me/hmsjjq
（`scripts/publish_channel.sh`，只鉴权版 tag 构建）并挂 GitHub
Release，注入取 Release 基础包。APK 约 90MB 超 Bot API 云端
50MB 上限：仓库 Secret 配 `TG_CHANNEL_BOT_TOKEN`（频道管理员
机器人令牌）+ `TG_API_ID`/`TG_API_HASH` 时 CI 起本地
telegram-bot-api 发文件本体；只配令牌先发版本消息+链接；
没配只警告不打失败构建。

部署：Vercel 与 CF 两路同代码（`tg_auth_vercel/scripts/sync_worker.sh`
同步后部署 Vercel，CF 同步部署）；新路由 `/dl/pkg`、
`/bind/claim-package`、`/api/download-personal` 已进 vercel.json
rewrites。壳侧读标识随下一整包（原生 sourceDir 通道），热补丁
带不了；旧版下个人包照常安装、填注册 ID 验证。
