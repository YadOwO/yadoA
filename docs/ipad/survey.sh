#!/bin/zsh
# iPad 适配截图巡检：在 iPad 13 和 iPad mini 上按竖屏、横屏各跑一遍 IPadSurveyUITests，导出截图。
#
# 流程：检查磁盘可用空间 → 建/复用两台 iPad 模拟器 → build-for-testing 一次 →
# 每台设备 × 竖屏/横屏各跑一遍 test-without-building（关掉并行测试）→
# 用 xcresulttool export attachments 导出附件，按附件名改名放到 raw/<ipad13|ipadmini>-<portrait|landscape>/<名字>.png。
#
# 用法（在 mini 上，源码目录为 ~/ipad-survey/src）：
#   docs/ipad/survey.sh
# 只重跑不重新编译：BUILD=0 docs/ipad/survey.sh
# 只跑其中一台设备的一个方向（调试用）：IPAD_SURVEY_ONLY=ipadmini-landscape docs/ipad/survey.sh
#
# 磁盘看门狗：运行期间每 5 秒检查根分区可用空间，低于 5 GB 就停掉当前 xcodebuild 并退出。
# 依赖：xcrun、xcodebuild、python3、rsync 环境与 docs/promo/record.sh 相同；DerivedData 放在 ~/ipad-survey/derived。
set -euo pipefail

DIR="${0:A:h}"
ROOT="${DIR:h:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED="${DERIVED_DATA:-$HOME/ipad-survey/derived}"
RAW="${IPAD_SURVEY_OUT:-$DIR/raw}"
RUNTIME="${SIM_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}"
DEVICE_13_NAME="yadoA iPad 13"
DEVICE_MINI_NAME="yadoA iPad mini"
DEVICE_13_TYPE="com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB"
DEVICE_MINI_TYPE="com.apple.CoreSimulator.SimDeviceType.iPad-mini-A17-Pro"

LOGS="$RAW/.logs"
RESULTS="$RAW/.results"
EXPORTS="$RAW/.exports"
PID_FILE="$RAW/.xcodebuild.pid"
WATCHDOG_STOP="$RAW/.watchdog-stop"
WATCHDOG_TRIPPED="$RAW/.watchdog-tripped"
WATCHDOG_LOG="$LOGS/watchdog.log"
BUILD_LOG="$LOGS/build.log"
WATCHDOG_PID=""

mkdir -p "$RAW" "$LOGS" "$RESULTS" "$EXPORTS"

# 开始前确认可用空间不少于 6 GB。
avail_kb=$(df -k / | awk 'NR==2 {print $4}')
if (( avail_kb < 6 * 1024 * 1024 )); then
  echo "❌ 根分区可用空间不足 6 GB（当前 $(( avail_kb / 1024 )) MB），先清理再跑。" >&2
  exit 1
fi
echo "› 启动前根分区可用空间：$(( avail_kb / 1024 )) MB"

rm -f "$WATCHDOG_STOP" "$WATCHDOG_TRIPPED" "$WATCHDOG_LOG" "$PID_FILE"

# 后台看门狗：可用空间低于 5 GB 就 kill 当前 xcodebuild 进程并标记。
start_watchdog() {
  (
    while true; do
      [[ -f "$WATCHDOG_STOP" ]] && break
      local_kb=$(df -k / | awk 'NR==2 {print $4}')
      if (( local_kb < 5 * 1024 * 1024 )); then
        echo "$(date '+%F %T') 根分区可用空间 ${local_kb} KB 低于 5 GB，停止 xcodebuild" >> "$WATCHDOG_LOG"
        touch "$WATCHDOG_TRIPPED"
        if [[ -f "$PID_FILE" ]]; then
          pid=$(cat "$PID_FILE" 2>/dev/null || true)
          if [[ -n "$pid" ]]; then
            pkill -TERM -P "$pid" 2>/dev/null || true
            kill -TERM "$pid" 2>/dev/null || true
            sleep 2
            pkill -KILL -P "$pid" 2>/dev/null || true
            kill -KILL "$pid" 2>/dev/null || true
          fi
        fi
        break
      fi
      sleep 5
    done
  ) &
  WATCHDOG_PID=$!
}

stop_watchdog() {
  touch "$WATCHDOG_STOP"
  if [[ -n "$WATCHDOG_PID" ]]; then
    kill "$WATCHDOG_PID" 2>/dev/null || true
    wait "$WATCHDOG_PID" 2>/dev/null || true
    WATCHDOG_PID=""
  fi
}

# 在后台跑命令并记下 pid，看门狗据此停掉它。
run_xcodebuild() {
  "$@" &
  local pid=$!
  echo "$pid" > "$PID_FILE"
  local rc=0
  wait "$pid" || rc=$?
  rm -f "$PID_FILE"
  if [[ -f "$WATCHDOG_TRIPPED" ]]; then
    echo "⚠️ 根分区可用空间低于 5 GB，看门狗已停止 xcodebuild，脚本退出。" >&2
    return 2
  fi
  return $rc
}

device() { # $1 名字  $2 设备类型
  local udid
  udid=$(xcrun simctl list devices available | grep "$1 (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' || true)
  [[ -n "$udid" ]] || udid=$(xcrun simctl create "$1" "$2" "$RUNTIME")
  echo "$udid"
}

shutdown_device() {
  [[ -n "${1:-}" ]] && xcrun simctl shutdown "$1" 2>/dev/null || true
}

prepare_sim() { # $1 udid
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b >/dev/null
  xcrun simctl status_bar "$1" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100 >/dev/null 2>&1 || true
  xcrun simctl ui "$1" appearance light >/dev/null 2>&1 || true
}

cleanup() {
  stop_watchdog
  if [[ -f "$PID_FILE" ]]; then
    local leftover
    leftover=$(cat "$PID_FILE" 2>/dev/null || true)
    if [[ -n "$leftover" ]]; then
      pkill -TERM -P "$leftover" 2>/dev/null || true
      kill -TERM "$leftover" 2>/dev/null || true
    fi
    rm -f "$PID_FILE"
  fi
  shutdown_device "${udid_13:-}"
  shutdown_device "${udid_mini:-}"
}
trap cleanup EXIT

udid_13=$(device "$DEVICE_13_NAME" "$DEVICE_13_TYPE")
udid_mini=$(device "$DEVICE_MINI_NAME" "$DEVICE_MINI_TYPE")
echo "› 模拟器：$DEVICE_13_NAME = $udid_13，$DEVICE_MINI_NAME = $udid_mini"

start_watchdog

if [[ "${BUILD:-1}" != 0 ]]; then
  echo "› 编译 Debug 包和 UI 测试（只编一次）"
  # 编译时只让 iPad 13 模拟器停在关机状态，不需要先启动模拟器。
  if ! run_xcodebuild xcodebuild build-for-testing -project "$ROOT/yadoA.xcodeproj" -scheme yadoA -configuration Debug \
      -destination "platform=iOS Simulator,id=$udid_13" -derivedDataPath "$DERIVED" -quiet >"$BUILD_LOG" 2>&1; then
    echo "❌ 编译失败，见 $BUILD_LOG" >&2
    tail -n 40 "$BUILD_LOG" >&2 || true
    exit 1
  fi
  echo "› 编译完成"
fi

xctestrun=$(ls -t "$DERIVED"/Build/Products/*.xctestrun 2>/dev/null | head -1 || true)
if [[ -z "$xctestrun" ]]; then
  echo "❌ 找不到 xctestrun，先跑一次编译。" >&2
  exit 1
fi
echo "› 使用 $xctestrun"

# 导出附件并按附件名改名；文本附件（NOTE-xxx）收集到 notes 文件。
export_attachments() { # $1 xcresult  $2 导出临时目录  $3 截图输出目录  $4 notes 文件
  local result=$1 export=$2 outdir=$3 notes=$4
  [[ -d "$result" ]] || { echo "  ⚠️ 没有 xcresult：$result"; return 0; }
  rm -rf "$export"
  mkdir -p "$export" "$outdir"
  if ! xcrun xcresulttool export attachments --path "$result" --output-path "$export" >/dev/null 2>&1; then
    echo "  ⚠️ xcresulttool 导出附件失败：$result"
    return 0
  fi
  python3 - "$export" "$outdir" "$notes" <<'PY'
import json, os, shutil, sys

export, outdir, notes_path = sys.argv[1:4]
manifest_path = os.path.join(export, "manifest.json")
if not os.path.exists(manifest_path):
    print("  ⚠️ 导出目录里没有 manifest.json")
    sys.exit(0)

with open(manifest_path, encoding="utf-8") as f:
    data = json.load(f)

groups = data if isinstance(data, list) else data.get("attachments", data.get("tests", []))
notes = []
count = 0
for group in groups:
    attachments = group.get("attachments", []) if isinstance(group, dict) else []
    for att in attachments:
        exported = att.get("exportedFileName", "")
        name = att.get("suggestedHumanReadableName") or ""
        if not exported or not name:
            continue
        src = os.path.join(export, exported)
        if not os.path.exists(src):
            continue
        stem = os.path.splitext(name)[0]
        # xcresulttool 的 suggestedHumanReadableName 形如「01-home_0_UUID.png」，取第一段作为附件名。
        base = stem.split("_")[0]
        if base.startswith("NOTE-"):
            try:
                text = open(src, encoding="utf-8", errors="replace").read().strip()
            except Exception as error:
                text = f"{name}: （读取失败：{error}）"
            if text:
                notes.append(text)
        elif any(base.startswith(f"{i:02d}-") for i in range(1, 26)):
            dst = os.path.join(outdir, base + ".png")
            shutil.copyfile(src, dst)
            count += 1
            print(f"  {os.path.basename(outdir)}/{base}.png")
if notes:
    with open(notes_path, "w", encoding="utf-8") as f:
        f.write("\n".join(notes) + "\n")
print(f"  {os.path.basename(outdir)}：导出 {count} 张截图，{len(notes)} 条说明")
PY
}

run_one() { # $1 标签  $2 udid  $3 方向
  local label=$1 udid=$2 orientation=$3
  local result="$RESULTS/$label.xcresult"
  local export="$EXPORTS/$label"
  local log="$LOGS/$label-xcodebuild.log"
  local notes="$RAW/$label-notes.txt"
  local outdir="$RAW/$label"

  rm -rf "$result" "$export" "$outdir" "$log" "$notes"
  mkdir -p "$outdir"
  prepare_sim "$udid"

  echo "› 跑 $label（$orientation）"
  local rc=0
  run_xcodebuild env TEST_RUNNER_IPAD_SURVEY=1 TEST_RUNNER_IPAD_ORIENTATION="$orientation" \
      xcodebuild test-without-building -xctestrun "$xctestrun" \
      -destination "platform=iOS Simulator,id=$udid" \
      -parallel-testing-enabled NO \
      -test-timeouts-enabled YES \
      -default-test-execution-time-allowance 180 \
      -maximum-test-execution-time-allowance 240 \
      -only-testing:"yadoAUITests/IPadSurveyUITests" \
      -resultBundlePath "$result" >"$log" 2>&1 || rc=$?
  if (( rc != 0 )); then
    echo "  ⚠️ $label 有测试失败或超时，继续导出已产生的附件（见 $log）"
  fi

  export_attachments "$result" "$export" "$outdir" "$notes"

  # 看门狗因磁盘空间不足中止了 xcodebuild：保留已导出的截图后直接退出，EXIT trap 负责停看门狗、关模拟器
  if (( rc == 2 )) || [[ -f "$WATCHDOG_TRIPPED" ]]; then
    echo "❌ 磁盘可用空间不足，已停止巡检。" >&2
    exit 1
  fi
}

for spec in "ipad13:$udid_13" "ipadmini:$udid_mini"; do
  label=${spec%%:*}
  udid=${spec#*:}
  # 同一时间只开一台模拟器：换设备前先 shutdown 另一台。
  if [[ "$label" == ipad13 ]]; then
    shutdown_device "$udid_mini"
  else
    shutdown_device "$udid_13"
  fi
  for orientation in portrait landscape; do
    if [[ -n "${IPAD_SURVEY_ONLY:-}" && "$IPAD_SURVEY_ONLY" != "$label-$orientation" ]]; then
      continue
    fi
    run_one "$label-$orientation" "$udid" "$orientation"
  done
done

echo "› 完成。截图在 $RAW/<ipad13|ipadmini>-<portrait|landscape>/"
