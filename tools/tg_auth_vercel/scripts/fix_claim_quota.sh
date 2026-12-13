#!/usr/bin/env bash
# claim quota_exceeded 定根修复一键脚本（2026-12-13）。
# 根因：Vercel Blob Hobby 高级操作（list/put）月额度 2000，旧
# Blob KV 每 get 一次 list，半天烧完、内容读被封，claim 假码
# 也回 quota_exceeded。修复：生产存储切 Upstash Redis 免费档
# （Marketplace 装 upstash-kv 自动注入 KV_REST_API_*，store.js
# 优先认 Redis），绑定从 CF KV 迁回，预设池重生成，重新部署，
# 真验假码 invalid_reg，群通知明示旧 ID 作废重新领。
#
# 必备 env（只临时用、不落盘、不打印）：
# VERCEL_TOKEN Vercel 账号令牌
# CF_TOKEN Cloudflare 令牌（读 KV 迁绑定）
# BOT_TOKEN 鉴权机器人令牌（群通知）
# 可选：VERCEL_TEAM（团队 slug/id）、SKIP_POOL_REGEN=1
set -euo pipefail
cd "$(dirname "$0")/.."
: "${VERCEL_TOKEN:?缺 VERCEL_TOKEN}"
: "${CF_TOKEN:?缺 CF_TOKEN}"
: "${BOT_TOKEN:?缺 BOT_TOKEN}"
export CF_ACCOUNT_ID="${CF_ACCOUNT_ID:-41c88c3aa69cc6e546a2256f56d62b66}"
export CF_KV_NAMESPACE_ID="${CF_KV_NAMESPACE_ID:-b147cbf896114b77bb9e3db03e4d8011}"
BASE="${AUTH_BASE_URL:-https://hongmeng-tg-auth.vercel.app}"
GROUP_ID="${GROUP_ID:--1003922090397}"
VC="npx --yes vercel@latest"
TEAM_ARG=()
[ -n "${VERCEL_TEAM:-}"] && TEAM_ARG=(--scope "$VERCEL_TEAM")

bash scripts/sync_worker.sh
node --test test.mjs

TMPD="$(mktemp -d)"
cleanup() { rm -rf "$TMPD".env.local;}
trap cleanup EXIT

echo "== link 项目 hongmeng-tg-auth =="
$VC link --yes --project hongmeng-tg-auth --token "$VERCEL_TOKEN" "${TEAM_ARG[@]}"

echo "== 装 Upstash Redis 免费档（已装则跳过报错继续） =="
$VC install upstash/upstash-kv --name hongmeng-tg-auth-kv \
--token "$VERCEL_TOKEN" "${TEAM_ARG[@]}" || \
echo "install 非零退出：可能已装，继续验 env"

echo "== 拉 env 到临时文件取 KV_REST_API_*（用完即删） =="
$VC env pull "$TMPD/.env" --yes --environment production \
--token "$VERCEL_TOKEN" "${TEAM_ARG[@]}" >/dev/null
set -a; # shellcheck disable=SC1091
source "$TMPD/.env"; set +a
if [ -z "${KV_REST_API_URL:-}"] && [ -z "${UPSTASH_REDIS_REST_URL:-}"]; then
echo "env 里没有 KV_REST_API_*/UPSTASH_*：Upstash 没装上，先在" >&2
echo "Vercel 项目 Storage/Marketplace 手装 Upstash Redis 免费档再重跑" >&2
exit 1
fi
echo "Redis env 已注入（值不打印）"

echo "== CF KV 绑定迁 Redis（device/tg/config） =="
node scripts/migrate_kv.mjs

if [ "${SKIP_POOL_REGEN:-}"!= "1"]; then
echo "== 预设池重生成 2000 写 Redis（旧池在被封 Blob 里读不回） =="
node../tg_auth_worker/gen_preset_pool.mjs 2000 90 "$TMPD/pool" >/dev/null
POOL_FILE="$TMPD/pool/preset_pool.json" node --input-type=module -e "
import { readFileSync} from 'node:fs';
import { makeKv} from './lib/store.js';
const pool = readFileSync(process.env.POOL_FILE, 'utf8');
await makeKv().put('preset:pool', pool);
const back = JSON.parse(await makeKv().get('preset:pool'));
console.log('preset:pool 已写 Redis，ID 数', Object.keys(back.ids).length);
"
fi

echo "== 部署 production =="
$VC deploy --prod --yes --token "$VERCEL_TOKEN" "${TEAM_ARG[@]}"

echo "== 真验：ping / 假码 claim 应 invalid_reg / 未绑定 check =="
curl -fsS "$BASE/api/ping"; echo
CLAIM="$(curl -fsS -X POST -H 'content-type: application/json' \
-d '{"device_id":"0123456789abcdef0123456789abcdef","reg_id":"ZZZZZZZZZZ"}' \
"$BASE/bind/claim")"
echo "fake claim: $CLAIM"
case "$CLAIM" in
*invalid_reg*) echo "假码 invalid_reg 验通";;
*) echo "假码未回 invalid_reg，修复未生效，不发群通知" >&2; exit 1;;
esac
curl -fsS -X POST -H 'content-type: application/json' \
-d '{"device_id":"0123456789abcdef0123456789abcdef"}' "$BASE/check"; echo

echo "== 群通知明示 =="
curl -fsS "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
-H 'content-type: application/json' \
-d "{\"chat_id\":$GROUP_ID,\"text\":\"注册 ID 填了连不上（额度满提示）已修复：存储已切换，注册恢复。之前领的注册 ID 已作废，请私聊机器人重新领取再填；已绑定成功的设备不用重新注册，今天新绑若失效重新注册一次即可。面板请从机器人底部菜单按钮打开，旧消息按钮不要点。\"}" \
| head -c 200; echo
echo "完成：claim 全链验通 + 群通知已发"
