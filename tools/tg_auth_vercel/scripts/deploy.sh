#!/usr/bin/env bash
# 部署到 Vercel 并切 webhook。令牌/密钥只经 env 临时传入，不落盘。
#
# 必备 env：
#   VERCEL_TOKEN            Vercel 账号令牌（vercel.com/account/tokens）
#   BOT_TOKEN SOURCE_KEY SIGNING_KEY_JWK WEBHOOK_SECRET
#                           与 CF 版同一套值（从 CF secret 同步过来，
#                           凭证/内置源密钥不变，已绑定设备无感）
#   UPSTASH_REDIS_REST_URL UPSTASH_REDIS_REST_TOKEN
#                           或 Marketplace 集成自动注入 KV_REST_API_*
# 可选 env：
#   PANEL_URL（默认 https://hongmeng-tg-auth.vercel.app/panel 直达，
#              CF 额度满时 tgauth 面板 1027，不许指 CF）
#   AUTH_BASE_URL（webhook 目标，默认 https://tgauth.ystv.top；
#                  没迁域名时填 https://<项目>.vercel.app）
#   CHAT_ID RELEASE_REPO CHANNEL_URL SITES_JSON（同 CF 版 vars）
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/sync_worker.sh
node --test test.mjs

: "${VERCEL_TOKEN:?缺 VERCEL_TOKEN，用户给令牌后重跑}"
for v in BOT_TOKEN SOURCE_KEY SIGNING_KEY_JWK WEBHOOK_SECRET; do
  : "${!v:?缺 $v}"
done
if [ -z "${UPSTASH_REDIS_REST_URL:-}" ] && [ -z "${KV_REST_API_URL:-}" ]; then
  echo "缺 Upstash 变量：先在 Vercel Marketplace 装 Upstash Redis 集成，" >&2
  echo "或手动给 UPSTASH_REDIS_REST_URL/TOKEN" >&2
  exit 1
fi

AUTH_BASE_URL="${AUTH_BASE_URL:-https://tgauth.ystv.top}"
export PANEL_URL="${PANEL_URL:-https://hongmeng-tg-auth.vercel.app/panel}"
export CHAT_ID="${CHAT_ID:--1004456248152}"
export RELEASE_REPO="${RELEASE_REPO:-hoyittvggfh45/wanyuan-tongguan}"
export CHANNEL_URL="${CHANNEL_URL:-https://t.me/+KcwQEM-7SqA0M2Rl}"

VC="npx --yes vercel@latest"
$VC link --yes --token "$VERCEL_TOKEN"
for v in BOT_TOKEN SOURCE_KEY SIGNING_KEY_JWK WEBHOOK_SECRET \
         UPSTASH_REDIS_REST_URL UPSTASH_REDIS_REST_TOKEN \
         KV_REST_API_URL KV_REST_API_TOKEN \
         PANEL_URL CHAT_ID RELEASE_REPO CHANNEL_URL SITES_JSON; do
  if [ -n "${!v:-}" ]; then
    printf '%s' "${!v}" | $VC env add "$v" production --force --token "$VERCEL_TOKEN"
  fi
done
$VC deploy --prod --yes --token "$VERCEL_TOKEN"

echo "验活 $AUTH_BASE_URL/api/ping"
curl -fsS "$AUTH_BASE_URL/api/ping"; echo

# 切 webhook（allowed_updates 含 chat_member，退群立即失效靠它）
curl -fsS "https://api.telegram.org/bot${BOT_TOKEN}/setWebhook" \
  -H 'content-type: application/json' \
  -d "{\"url\":\"$AUTH_BASE_URL/bot\",\"secret_token\":\"$WEBHOOK_SECRET\",\"allowed_updates\":[\"message\",\"callback_query\",\"my_chat_member\",\"chat_member\"]}"
echo
curl -fsS "https://api.telegram.org/bot${BOT_TOKEN}/setChatMenuButton" \
  -H 'content-type: application/json' \
  -d "{\"menu_button\":{\"type\":\"web_app\",\"text\":\"鸿蒙视界面板\",\"web_app\":{\"url\":\"$PANEL_URL\"}}}"
echo
echo "完成：webhook -> $AUTH_BASE_URL/bot，面板 $PANEL_URL"
echo "回滚：把 webhook 指回 https://tgauth.ystv.top/bot（CF 版）即可，数据见 migrate_kv.mjs"
