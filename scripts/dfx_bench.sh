#!/usr/bin/env bash
# Collect a lightweight DFX baseline for the Android debug/release app and the
# connected HarmonyOS device. Run after a build/install; never mutates source.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/artifacts/verify-20261224/dfx-android-baseline.txt"
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
PKG="com.tomuch.tomuch"
HDC="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
OHOS_SERIAL="${OHOS_SERIAL:-}"
mkdir -p "$(dirname "$OUT")"
{
  echo "## Android DFX baseline $(date '+%F %T')"
  echo "device: $($ADB shell getprop ro.product.model 2>/dev/null | tr -d '\r')"
  echo "android: $($ADB shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')"
  $ADB shell am force-stop "$PKG" >/dev/null 2>&1 || true
  echo "--- cold start"
  $ADB shell am start -W -n "$PKG/.MainActivity" 2>&1 | sed 's/\r$//' | grep -E 'TotalTime|WaitTime|Status' || true
  sleep 8
  echo "--- pss"
  $ADB shell dumpsys meminfo "$PKG" 2>/dev/null | sed 's/\r$//' | grep -E 'TOTAL PSS|TOTAL RSS|Java Heap|Native Heap' | head -6 || true
  echo "--- gfxinfo"
  $ADB shell dumpsys gfxinfo "$PKG" 2>/dev/null | sed 's/\r$//' | grep -E 'Total frames|Janky frames|50th percent|90th percent|95th percent|99th percent' | head -8 || true
  echo "--- battery/network snapshot"
  $ADB shell dumpsys battery 2>/dev/null | sed 's/\r$//' | grep -E 'level:|status:|temperature:' | head -5 || true
} > "$OUT" 2>&1
if [[ -n "$OHOS_SERIAL" ]] && command -v devecocli >/dev/null; then
  OH_OUT="$ROOT/artifacts/verify-20261224/dfx-ohos-baseline.txt"
  {
    echo "## HarmonyOS DFX baseline $(date '+%F %T')"
    echo "device: $OHOS_SERIAL"
    echo "--- JANK event count (last 1m)"
    devecocli log --device "$OHOS_SERIAL" --bundle-name "$PKG" --level I --from 1m --tail 5000 2>/dev/null | grep -c 'ReportJANKEvent' || true
    echo "--- external texture error count (last 1m)"
    devecocli log --device "$OHOS_SERIAL" --bundle-name "$PKG" --level E --from 1m --tail 5000 2>/dev/null | grep -c '40601000' || true
    echo "--- first frames (last 1m)"
    devecocli log --device "$OHOS_SERIAL" --bundle-name "$PKG" --level I --from 1m --tail 5000 2>/dev/null | grep -E 'first-frame fired|first-frame wait cleared|cold start finished' | tail -10 || true
  } > "$OH_OUT" 2>&1
fi
echo "Android baseline: $OUT"
