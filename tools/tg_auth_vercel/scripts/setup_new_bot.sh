#!/usr/bin/env bash
# 新机器人注册路一键接线（2026-12-13 用户令「使用另一个机器人
# 做新的注册」）。前提：用户已在 BotFather 建好新机器人并给出
# token，且 Vercel 已配 BOT_TOKEN_2/BOT_USERNAME_2 并重新部署
# （/bot2 才认新机器人）。本脚本只做 Telegram 侧接线：
# getMe 核身份 → setWebhook /bot2 → 菜单按钮指 Vercel 面板 →
# 命令菜单。令牌只经 env 临时传入，不落盘、不回显。
#
# 必备 env：NEW_BOT_TOKEN（新机器人 token）
# 可选 env：AUTH_BASE_URL（默认 Vercel 直达）、PANEL_URL、
#           WEBHOOK_SECRET_2（与 Vercel env 里配的一致，未配
#           则用 WEBHOOK_SECRET）
set -euo pipefail
: "${NEW_BOT_TOKEN:?缺 NEW_BOT_TOKEN：先在 BotFather 建新机器人拿 token}"
AUTH_BASE_URL="${AUTH_BASE_URL:-https://hongmeng-tg-auth.vercel.app}"
PANEL_URL="${PANEL_URL:-https://hongmeng-tg-auth.vercel.app/panel}"
SECRET="${WEBHOOK_SECRET_2:-${WEBHOOK_SECRET:?缺 WEBHOOK_SECRET_2 或 WEBHOOK_SECRET}}"
API="https://api.telegram.org/bot${NEW_BOT_TOKEN}"
echo "核新机器人身份："
curl -fsS "$API/getMe" | python3 -c \
  'import sys,json; r=json.load(sys.stdin)["result"]; print("@"+r["username"], r.get("first_name",""))'
curl -fsS "$API/setWebhook" -H 'content-type: application/json' \
  -d "{\"url\":\"$AUTH_BASE_URL/bot2\",\"secret_token\":\"$SECRET\",\"allowed_updates\":[\"message\",\"callback_query\",\"my_chat_member\",\"chat_member\"]}"
echo
curl -fsS "$API/setChatMenuButton" -H 'content-type: application/json' \
  -d "{\"menu_button\":{\"type\":\"web_app\",\"text\":\"万源同观面板\",\"web_app\":{\"url\":\"$PANEL_URL\"}}}"
echo
curl -fsS "$API/setMyCommands" -H 'content-type: application/json' \
  -d '{"commands":[{"command":"start","description":"直接注册"},{"command":"panel","description":"打开面板"},{"command":"mydev","description":"我的设备"},{"command":"status","description":"鉴权状态"},{"command":"download","description":"软件下载"},{"command":"feedback","description":"反馈问题·收bug"},{"command":"help","description":"使用帮助"}]}'
echo
echo "完成。还差一步人工：把新机器人拉进鸿蒙群并设管理员"
echo "（退群立即失效靠它收 chat_member；查群有旧机器人互备）。"
echo "然后私聊新机器人发 /start，在群内应直接收到注册 ID。"
