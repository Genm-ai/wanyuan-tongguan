#!/usr/bin/env bash
# 热更新发布脚本（2026-12-15 用户令不用重装、重启即生效）。
#
# 前置（一次性，须用户本人）：注册 Shorebird（Google/Microsoft 登录），
# 建正式版 app 拿 app_id，服务账号令牌进 GitHub Secret SHOREBIRD_TOKEN，
# app_id 进仓库 Variables SHOREBIRD_APP_ID。令牌不入仓、不进聊天。
#
# 用法：
#   SHOREBIRD_APP_ID=<uuid> scripts/hot_update.sh baseline
#       发基线整包（带更新器，用户覆盖装这一次）。先 --no-upload 构建，
#       本地/CI lineage 双签后再 upload-from 发布，与现签名步兼容。
#   SHOREBIRD_APP_ID=<uuid> scripts/hot_update.sh patch [--track beta]
#       给当前基线打 Dart 补丁：后台下载，重启生效，不用重装。
#       补丁只许动 lib/ Dart；原生/assets/权限变更必须发新基线整包，
#       CLI 检出这类变更会警告拦截，不许强发。
#
# 正式/测试各一个 app_id 分开推，补丁必须与基线同 dart-define
# （测试版带 HMYS_TEST=true，见 android-apk.yml）。
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -z "${SHOREBIRD_APP_ID:-}" ]; then
  echo "缺 SHOREBIRD_APP_ID：先注册 Shorebird 建 app，app_id 走环境变量/仓库 Variables，不入仓" >&2
  exit 1
fi
command -v shorebird >/dev/null || {
  echo "没装 shorebird CLI：curl --proto '=https' --tlsv1.2 https://raw.githubusercontent.com/shorebirdtech/shorebird/main/install.sh -sSf | bash" >&2
  exit 1
}

# shorebird.yaml 由 app_id 现生成（不入仓，见 .gitignore）。
# auto_update:false，检查下载走壳内主动查+弹重启确认。
cat > shorebird.yaml <<YAML
app_id: $SHOREBIRD_APP_ID
auto_update: false
flutter_version: ${FLUTTER_VERSION:-3.50.0}
YAML

cmd="${1:-}"
shift || true
case "$cmd" in
  baseline)
    # arm64 单架构与现行整包口径一致；--no-upload 先构建，
    # 双签（CI lineage 步）后用 upload-from 发布同一产物。
    shorebird release android --artifact apk \
      --target-platform android-arm64 \
      --flutter-version="${FLUTTER_VERSION:-3.50.0}" --no-upload "$@"
    echo "基线包已构建未上传：双签后执行 shorebird release --upload-from build/shorebird/release-android.json 发布"
    ;;
  patch)
    shorebird patch android --target-platform android-arm64 "$@"
    ;;
  *)
    echo "用法: SHOREBIRD_APP_ID=<uuid> $0 baseline|patch [--track beta]" >&2
    exit 1
    ;;
esac
