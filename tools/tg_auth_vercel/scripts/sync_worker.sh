#!/usr/bin/env bash
# worker.js 单一事实源在 ../tg_auth_worker/worker.js（CF 版在跑同一份），
# Vercel 部署目录自带副本，改业务先改源再跑本脚本同步，单测守漂移。
set -euo pipefail
cd "$(dirname "$0")/.."
cp ../tg_auth_worker/worker.js lib/worker.js
echo "已同步 lib/worker.js <- ../tg_auth_worker/worker.js"
