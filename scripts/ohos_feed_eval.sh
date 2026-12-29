#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE="${DEVICE:-3UJ0225616008347}"
WAIT="${WAIT:-15}"
SWIPES="${SWIPES:-10}"
INTERVAL="${INTERVAL:-1}"
ITER="${ITER:-1}"
HDC="${HDC:-/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc}"
OUT="${OUT:-/tmp/feed-eval}"
mkdir -p "$OUT"
for i in $(seq 1 "$ITER"); do
  "$HDC" -t "$DEVICE" shell aa force-stop com.tomuch.tomuch >/dev/null 2>&1 || true
  sleep 1
  LOG="$OUT/run-${i}.log"
  sudo_cmd=""
  # Stream hilog directly; devecocli --follow was empty when backgrounded.
  ( "$HDC" -t "$DEVICE" shell "hilog | grep -F com.tomuch" > "$LOG" 2>/dev/null ) &
  LOGPID=$!
  sleep 2
  "$HDC" -t "$DEVICE" shell aa start -a EntryAbility -b com.tomuch.tomuch >/dev/null 2>&1 || true
  sleep "$WAIT"
  for j in $(seq 1 "$SWIPES"); do
    "$HDC" -t "$DEVICE" shell uitest uiInput swipe 660 1450 660 650 3000 >/dev/null 2>&1 || true
    sleep "$INTERVAL"
  done
  sleep "${POST_WAIT:-5}"
  kill "$LOGPID" 2>/dev/null || true
  # The remote hilog pipeline exits when hdc disconnects; wait briefly.
  sleep 1
  wait "$LOGPID" 2>/dev/null || true
  echo "=== run $i ==="
  python3 "$ROOT/scripts/parse_feed_log.py" "$LOG" || true
done
