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
#   AUTH_BASE_URL（webhook 目标，默认 Vercel 直达；指 CF 的
#                  tgauth 额度满时面板/webhook 全 1027，不许再指）
#   BOT_TOKEN_2 BOT_USERNAME_2 WEBHOOK_SECRET_2（可选，新机器人
#                  注册路：配了就一并设 /bot2 webhook+菜单按钮）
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

AUTH_BASE_URL="${AUTH_BASE_URL:-https://hongmeng-tg-auth.vercel.app}"
export PANEL_URL="${PANEL_URL:-https://hongmeng-tg-auth.vercel.app/panel}"
export CHAT_ID="${CHAT_ID:--1003922090397}"
export RELEASE_REPO="${RELEASE_REPO:-hoyittvggfh45/wanyuan-tongguan}"
export CHANNEL_URL="${CHANNEL_URL:-https://t.me/+KcwQEM-7SqA0M2Rl}"

VC="npx --yes vercel@latest"
$VC link --yes --token "$VERCEL_TOKEN"
for v in BOT_TOKEN BOT_TOKEN_2 BOT_USERNAME BOT_USERNAME_2 \
         SOURCE_KEY SIGNING_KEY_JWK WEBHOOK_SECRET WEBHOOK_SECRET_2 \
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
  -d "{\"menu_button\":{\"type\":\"web_app\",\"text\":\"万源同观面板\",\"web_app\":{\"url\":\"$PANEL_URL\"}}}"
echo
# 命令菜单（含群里 /menu 呼唤、/checkin 签到；群命令靠 webhook
# message 更新，allowed_updates 已含 message）
curl -fsS "https://api.telegram.org/bot${BOT_TOKEN}/setMyCommands" \
  -H 'content-type: application/json' \
  -d '{"commands":[{"command":"menu","description":"群菜单·打开面板/注册/签到"},{"command":"start","description":"主菜单·要注册ID"},{"command":"checkin","description":"签到保活"},{"command":"panel","description":"打开面板"},{"command":"mydev","description":"我的设备"},{"command":"status","description":"鉴权状态"},{"command":"download","description":"软件下载"},{"command":"feedback","description":"反馈问题·收bug"},{"command":"help","description":"使用帮助"}]}'
echo
# 新机器人（可选）：webhook 指 /bot2、菜单按钮同指 Vercel 面板，
# 与旧机器人共用存储/绑定/预设池；还须把新机器人拉进鸿蒙群设
# 管理员（退群事件靠它，查群有旧机器人互备不挡注册）。
if [ -n "${BOT_TOKEN_2:-}" ]; then
  curl -fsS "https://api.telegram.org/bot${BOT_TOKEN_2}/setWebhook" \
    -H 'content-type: application/json' \
    -d "{\"url\":\"$AUTH_BASE_URL/bot2\",\"secret_token\":\"${WEBHOOK_SECRET_2:-$WEBHOOK_SECRET}\",\"allowed_updates\":[\"message\",\"callback_query\",\"my_chat_member\",\"chat_member\"]}"
  echo
  curl -fsS "https://api.telegram.org/bot${BOT_TOKEN_2}/setChatMenuButton" \
    -H 'content-type: application/json' \
    -d "{\"menu_button\":{\"type\":\"web_app\",\"text\":\"万源同观面板\",\"web_app\":{\"url\":\"$PANEL_URL\"}}}"
  echo
  echo "新机器人 webhook -> $AUTH_BASE_URL/bot2（记得拉进鸿蒙群设管理员）"
fi
echo "完成：webhook -> $AUTH_BASE_URL/bot，面板 $PANEL_URL"
echo "回滚：webhook 指回 CF 版即可（额度恢复后），数据见 migrate_kv.mjs"
