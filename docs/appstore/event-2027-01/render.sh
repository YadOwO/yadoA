#!/bin/bash
# 出「新年第一罐」活动图：卡片 3840×2160、详情 2160×3840，用无头 Chrome 截 event.html。
# 用法：render.sh [版本…]，默认 a b c；成品在 out/。
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p out
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
shot() {
  local profile; profile=$(mktemp -d)
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --user-data-dir="$profile" --force-device-scale-factor=2 \
    --window-size="$3" --virtual-time-budget=20000 --screenshot="$PWD/out/$1-$2.png" "file://$PWD/event.html?v=$1&s=$2" >/dev/null 2>&1
  rm -rf "$profile"
}
[ $# -gt 0 ] || set -- a b c
for v in "$@"; do shot "$v" card 1920,1080 & shot "$v" detail 1080,1920 & done
wait
ls -la out
