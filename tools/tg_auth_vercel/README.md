# 鸿蒙视界 TG 鉴权机器人 · Vercel 版

2026-12-13 用户定：机器人从 Cloudflare 迁 Vercel（CF KV 免费写
1000/日先满，注册被卡）。业务代码与 CF 版同一份
`../tg_auth_worker/worker.js`，本目录只做平台适配：

- `api/index.js`：Vercel Functions 入口，Node req/res ↔ Web
  Request/Response；`vercel.json` rewrites 把 /panel /bot /check
  /bind/claim /api/panel /api/reg /api/ping 全指进来带 `__path`，
  路由表与 CF 版一致，面板/webhook/注册全链保留。
- `lib/store.js`：Upstash Redis REST 实现 KV 接口
  get/put(expirationTtl)/delete。Vercel KV 已并入 Upstash，
  从 Vercel Marketplace 装 Upstash Redis 集成自动注入
  `KV_REST_API_URL/TOKEN`；文件式存储不适用（函数文件系统只读、
  实例不共享），绑定数据必须外部 KV。
- `lib/worker.js`：源文件副本，`scripts/sync_worker.sh` 同步，
  `test.mjs` 守漂移。改业务改源文件再同步。

## 额度口径（2026-12 查）

- Vercel Hobby：函数调用 100 万/月、流量 100GB/月，够用；
  注意 Hobby 条款为个人非商用，超量不能买、等下月或升 Pro $20/月。
- Upstash Redis 免费：50 万命令/月、250MB、10GB 流量。
  对比 CF KV 写 1000/日：注册/check 写不再是瓶颈；
  现有节流（check 12h 落盘、Release 10 分钟缓存等）保留，
  按 12-13 实测流量（Worker 请求约 1 万/日）月命令量远低于 50 万。

## 环境变量清单

密钥（与 CF 版同一套值，凭证/内置源密钥不变，已绑定无感）：

| 变量 | 说明 |
|---|---|
| `BOT_TOKEN` | 机器人令牌 |
| `SOURCE_KEY` | 内置源密钥 |
| `SIGNING_KEY_JWK` | 凭证签名私钥 JWK |
| `WEBHOOK_SECRET` | webhook secret_token |
| `UPSTASH_REDIS_REST_URL` / `UPSTASH_REDIS_REST_TOKEN` | Upstash REST（或 Marketplace 注入的 `KV_REST_API_URL` / `KV_REST_API_TOKEN`，二选一） |

普通变量（deploy.sh 有默认值）：`PANEL_URL`、`CHAT_ID`、
`RELEASE_REPO`、`CHANNEL_URL`、可选 `SITES_JSON`。

## 部署（缺 Vercel 令牌，等用户给）

1. 用户给 Vercel 令牌（vercel.com/account/tokens 建一个），
   并在 Vercel 项目 Marketplace 装 Upstash Redis（免费档）——
   或直接给 Upstash REST URL/Token。
2. 迁数据：`node scripts/migrate_kv.mjs`（CF KV 的
   device:/tg:/config: 迁到 Upstash，已绑定设备无感；
   一次性注册码与缓存不迁）。
3. 部署切流：`VERCEL_TOKEN=… BOT_TOKEN=… … bash scripts/deploy.sh`
   （同步代码→单测→设 env→deploy --prod→验 ping→setWebhook
   含 chat_member→setChatMenuButton）。
4. 域名：把 `tgauth.ystv.top` 在 CF DNS 改 CNAME 到
   `cname.vercel-dns.com` 并在 Vercel 项目加该域名，
   壳内鉴权地址与面板 URL 全不变、不用发新版；
   不迁域名则 webhook 先指 `https://<项目>.vercel.app/bot`，
   但壳 check/claim 仍打 tgauth.ystv.top（CF 版），
   必须迁域名或发壳新版改地址，二选一，推荐迁域名。
5. 回滚：webhook 指回 CF 版 `https://tgauth.ystv.top/bot`
   （域名没迁时）；域名已迁则 DNS 改回 CF Worker 路由。
   两边数据以切换时迁移为准，回滚后新绑定要反向迁一次。

## 验证

`node --test test.mjs`：同源不漂移、变量名两套、Redis 命令映射
（含 TTL）、报错抛错口径、/api/ping+/panel+/check 冒烟。
真部署后验：ping 200、面板打开自动注册、/start 私聊发码、
已绑定设备 /check 续期、退群失效。
