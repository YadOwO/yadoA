#!/bin/zsh
# 录宣传视频的素材：模拟器录屏 + 事件日志（触感、触摸、同步闪屏），以及地区和功能静帧。
#
# 流程：编译 Debug 包和 UI 测试 → 准备一台 iPhone 17 Pro Max（6.9 英寸，1320 × 2868）模拟器 → 固定状态栏 →
# 每个场景先开始录屏，再跑 PromoRecordingUITests 里对应的一段操作，录完从 App 容器拷出事件日志。
# App 端的录屏模式见 yadoA/Support/PromoRecording.swift，演示账本见 yadoA/Support/AppStoreScreenshotFixture.swift。
#
# 用法：docs/promo/record.sh [zh|en ...]，不带参数时录简体中文和美式英文。
#   只重录几个场景：SCENES="voice edit" docs/promo/record.sh zh
#   跳过静帧：STILLS=0；只截静帧：SCENES=none；跳过编译（刚编过）：BUILD=0
# 输出：raw/<语言>/<场景>.mp4 和 <场景>.events.jsonl；raw/stills/region-<地区>.png、feature-<名字>-<语言>.png
# iPhone Duo 两栏要展开内屏再横过来，simctl 做不到，这次不截
set -euo pipefail
# 录屏对机器负载很敏感：同时在渲染视频或跑别的模拟器时，测试进程可能连不上、画面也会掉帧，先等它们结束

DIR="${0:A:h}"
ROOT="${DIR:h:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED="${DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/yadoA-promo}"
SIM_NAME="yadoA Promo 6.9"
RUNTIME="${SIM_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}"
BUNDLE="top.yado1225.yadoA.dev"

langs=("$@")
(( ${#langs} )) || langs=(zh en)
scenes=(${=${SCENES:-voice edit delete month chart checkin onboarding}})
[[ "${SCENES:-}" == none ]] && scenes=()

device() { # $1 名字  $2 设备类型
  local udid
  udid=$(xcrun simctl list devices available | grep "$1 (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' || true)
  [[ -n "$udid" ]] || udid=$(xcrun simctl create "$1" "$2" "$RUNTIME")
  echo "$udid"
}

prepare() { # $1 udid
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b >/dev/null
  xcrun simctl status_bar "$1" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
  xcrun simctl ui "$1" appearance light
}

udid=$(device "$SIM_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max)

if [[ "${BUILD:-1}" != 0 ]]; then
  echo "› 编译 Debug 包和 UI 测试"
  xcodebuild build-for-testing -project "$ROOT/yadoA.xcodeproj" -scheme yadoA -configuration Debug \
    -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$DERIVED" -quiet
fi
xctestrun=$(ls -t "$DERIVED"/Build/Products/*.xctestrun | head -1)
app=$(find "$DERIVED/Build/Products/Debug-iphonesimulator" -maxdepth 1 -name "yadoA.app" | head -1)

echo "› 准备模拟器 $udid"
prepare "$udid"

# 每个场景：先录屏，再跑那一段操作，录完拷出事件日志
for lang in "${langs[@]}"; do
  mkdir -p "$DIR/raw/$lang"
  for scene in "${scenes[@]}"; do
    test="test${(C)scene}"
    [[ $scene == checkin ]] && test=testCheckIn
    out="$DIR/raw/$lang/$scene"
    echo "› 录 $lang/$scene"
    rm -f "$out.mp4" "$out.events.jsonl"
    # 测试失败时 xcodebuild 可能把模拟器关掉，每段都确认一遍开着、状态栏固定（重启后状态栏设置会丢）
    prepare "$udid"
    xcrun simctl io "$udid" recordVideo --codec=h264 --force "$out.mp4" >/dev/null 2>&1 &
    recorder=$!
    sleep 2
    # 关掉并行测试：开着时 xcodebuild 会克隆一台模拟器去跑，App 不在正在录的这台上；单段最多 3 分钟，卡住就放弃
    TEST_RUNNER_PROMO_LANG=$lang xcodebuild test-without-building -xctestrun "$xctestrun" \
      -destination "platform=iOS Simulator,id=$udid" \
      -parallel-testing-enabled NO -test-timeouts-enabled YES \
      -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
      -only-testing:"yadoAUITests/PromoRecordingUITests/$test" -quiet >"$out.test.log" 2>&1 \
      || echo "  ⚠️ 操作没跑完，看 $out.test.log"
    sleep 1
    kill -INT $recorder 2>/dev/null || true
    wait $recorder 2>/dev/null || true
    container=$(xcrun simctl get_app_container "$udid" "$BUNDLE" data 2>/dev/null || true)
    if [[ -n "$container" && -f "$container/Library/Caches/promo-events.jsonl" ]]; then
      cp "$container/Library/Caches/promo-events.jsonl" "$out.events.jsonl"
      echo "  $out.mp4（$(grep -c . "$out.events.jsonl") 条事件）"
    else
      echo "  ⚠️ 没拿到事件日志"
    fi
  done
done

[[ "${STILLS:-1}" == 0 ]] && exit 0

# 静帧：直接启动 App 截图。也带上 --promo-record：简体中文演示账户换成不带品牌的通用账户，宣传里不出现银行和钱包的标志
shot() { # $1 udid  $2 输出  $3 等待秒数  其余：启动参数
  local target=$1 file=$2 wait=$3; shift 3
  xcrun simctl terminate "$target" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$target" "$BUNDLE" --ui-testing-in-memory --promo-record -home.summary.amountsVisible YES "$@" >/dev/null
  sleep "$wait"
  xcrun simctl io "$target" screenshot "$file" >/dev/null 2>&1
  echo "  $file"
}

stills="$DIR/raw/stills"
mkdir -p "$stills"
xcrun simctl install "$udid" "$app"

echo "› 地区静帧（记账页，各地区的货币和格式）"
# 地区 语言 区域格式：没有日文、韩文界面，日本和韩国看到的是英文界面
regions=(US:en:en_US GB:en-GB:en_GB CA:en:en_CA AU:en:en_AU SG:en:en_SG JP:en:en_JP KR:en:en_KR HK:zh-Hant:zh_HK TW:zh-Hant:zh_TW)
for item in "${regions[@]}"; do
  code=${item%%:*}; rest=${item#*:}; language=${rest%%:*}; locale=${rest#*:}
  shot "$udid" "$stills/region-$code.png" 6 --appstore-scene home -AppleLanguages "($language)" -AppleLocale "$locale"
done

echo "› 功能静帧"
for lang in "${langs[@]}"; do
  case $lang in
    zh) lang_args=(-AppleLanguages "(zh-Hans)" -AppleLocale zh_CN) ;;
    en) lang_args=(-AppleLanguages "(en)" -AppleLocale en_US) ;;
  esac
  shot "$udid" "$stills/feature-chat-$lang.png" 12 --appstore-scene chat "${lang_args[@]}"
  shot "$udid" "$stills/feature-accounts-$lang.png" 7 --appstore-scene accounts "${lang_args[@]}"
  shot "$udid" "$stills/feature-charts-$lang.png" 7 --appstore-scene charts "${lang_args[@]}"
  xcrun simctl ui "$udid" appearance dark
  shot "$udid" "$stills/feature-dark-$lang.png" 7 --appstore-scene home "${lang_args[@]}"
  xcrun simctl ui "$udid" appearance light
done
xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null || true
