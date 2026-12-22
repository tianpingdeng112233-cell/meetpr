#!/usr/bin/env bash
# 验收冒烟：实装交卷后先跑它，再读代码。
#
# 一条命令做完：受影响 Swift 包的测试 → 整包构建学员演示包 → 改成并排包名
# → 装到 iPhone 17e 模拟器 → 冷启动 → 查启动崩溃 → 截图。任何一步失败即非零退出。
#
# 用法：scripts/accept-smoke.sh <用途后缀> [--skip-tests] [--packages "ChatUI StudentKit"]
#   <用途后缀>     包名变成 com.meetpr.<后缀>qa，与正式包和别的验收包并排安装。
#   --skip-tests   跳过 swift test（只想快速看能不能装机启动时用）。
#   --packages     要跑测试的 Swift 包（Modules/ 下的目录名），默认 ChatUI StudentKit CoachKit。
#
# 可用环境变量覆盖：SMOKE_OUT（默认 /tmp/meetpr-smoke-<后缀>）、SMOKE_LAUNCH_SECONDS（默认 8）、
# SMOKE_LAUNCH_ARGS（默认 "-demo-showcase"，追加到启动参数）、SMOKE_DERIVED（构建缓存目录，
# 默认每个后缀一份，约 5G；想复用已有缓存时指定）。
#
# 只用 iPhone 17e：其余三台模拟器另有用途，不得新建或改用别的机型。
# 模拟器的两个盲区，本脚本验不了，需要真机：没有相机（录制流程走不到）；
# AVFoundation 导出的成片不带叠加层（带角标成片以 macOS 上的导出测试和真机为准）。
set -euo pipefail

usage() { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2; }

suffix=''
skip_tests=false
packages='ChatUI StudentKit CoachKit'
while (($#)); do
  case "$1" in
    --skip-tests) skip_tests=true ;;
    --packages) shift; packages="${1:?--packages 需要一个值}" ;;
    -h|--help) usage; exit 0 ;;
    --*) usage; exit 2 ;;
    *) [[ -z "$suffix" ]] || { usage; exit 2; }; suffix="$1" ;;
  esac
  shift
done
[[ "$suffix" =~ ^[a-z][a-z0-9]{1,23}$ ]] || { echo '用途后缀须为小写字母开头的 2–24 位字母数字，例如 badge116' >&2; usage; exit 2; }

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
simulator='iPhone 17e'
bundle_id="com.meetpr.${suffix}qa"
out="${SMOKE_OUT:-/tmp/meetpr-smoke-$suffix}"
derived="${SMOKE_DERIVED:-$HOME/Library/Developer/Xcode/DerivedData/MeetPR-smoke-$suffix}"
launch_seconds="${SMOKE_LAUNCH_SECONDS:-8}"
read -r -a launch_args <<<"${SMOKE_LAUNCH_ARGS:--demo-showcase}"
mkdir -p "$out"

step() { printf '\n== %s\n' "$*"; }
fail() { printf '\n✗ 冒烟失败：%s\n   日志与截图在 %s\n' "$*" "$out" >&2; exit 1; }

udid="$(xcrun simctl list devices | grep -F "$simulator (" | grep -oE '[0-9A-F-]{36}' | head -1 || true)"
[[ -n "$udid" ]] || fail "找不到模拟器「${simulator}」"

if ! $skip_tests; then
  for package in $packages; do
    step "swift test · $package"
    swift test --package-path "Modules/$package" >"$out/test-$package.log" 2>&1 \
      || { grep -E '✘|error:|failed' "$out/test-$package.log" | head -20 >&2; fail "$package 测试失败（见 test-$package.log）"; }
    grep -E 'Test run with' "$out/test-$package.log" | tail -1
  done
fi

step '整包构建 MeetPR-DemoStudent'
xcodebuild -project MeetPR.xcodeproj -scheme MeetPR-DemoStudent -configuration DemoStudent \
  -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$derived" build >"$out/build.log" 2>&1 \
  || { grep -E ' error: ' "$out/build.log" | head -20 >&2; fail '构建失败（见 build.log）'; }
built="$derived/Build/Products/DemoStudent-iphonesimulator/MeetPR.app"
[[ -d "$built" ]] || fail '没有产出 MeetPR.app'

step "改成并排包名 $bundle_id"
app="$out/MeetPR.app"
rm -rf "$app"
cp -R "$built" "$app"
# 小组件扩展的包名必须以主包名为前缀；验收不需要它，直接去掉。
rm -rf "$app/PlugIns"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$app/Info.plist"
codesign --force --sign - --deep "$app" >"$out/codesign.log" 2>&1 || fail '重签名失败（见 codesign.log）'

step "装到 $simulator 并冷启动"
xcrun simctl bootstatus "$udid" -b >"$out/boot.log" 2>&1 || fail '模拟器启动失败（见 boot.log）'
others="$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null | grep -oE 'UIKitApplication:[A-Za-z0-9.]*meetpr[A-Za-z0-9.]*' | grep -v "$bundle_id" | sort -u | tr '\n' ' ' || true)"
[[ -z "$others" ]] || printf '   提示：这台模拟器上还有别的 MeetPR 包在运行（%s），冷启动会把本包切到前台。\n' "$others"
xcrun simctl install "$udid" "$app" || fail '安装失败'
touch "$out/.launch-started"
xcrun simctl launch --terminate-running-process "$udid" "$bundle_id" "${launch_args[@]}" >"$out/launch.log" 2>&1 || fail '启动失败（见 launch.log）'
sleep "$launch_seconds"

xcrun simctl io "$udid" screenshot "$out/launch.png" >/dev/null 2>&1 || true
# 先读完整列表，避免 grep -q 提前退出让上游收到 SIGPIPE，导致 pipefail 误报。
processes="$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null)" || fail "读不到模拟器进程列表（launchctl list）"
grep -q "UIKitApplication:$bundle_id\[" <<<"$processes" \
  || fail "启动 $launch_seconds 秒后进程不在了（多半是启动即崩）"
crash="$(find "$HOME/Library/Logs/DiagnosticReports" -name 'MeetPR-*.ips' -newer "$out/.launch-started" 2>/dev/null | head -1 || true)"
[[ -z "$crash" ]] || fail "产生了新的崩溃报告：$crash"

printf '\n✓ 冒烟通过：%s 已装到 %s 并正常启动\n   截图 %s\n' "$bundle_id" "$simulator" "$out/launch.png"
