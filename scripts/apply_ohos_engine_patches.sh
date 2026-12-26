#!/usr/bin/env bash
# Backport the HCPP wrapper touch-block fix from Flutter OHOS 3.47.9-dev.
#
# Why: HCPP platform views swallow long-press gestures before Flutter's gesture
# arena sees them. Upstream 3.47.9-dev adds "wrapper-touch-block": the HCPP
# wrapper blocks hit testing and injects touches through the events channel.
# We apply the same ArkTS patch to the local 3.47.7 engine source and repackage
# the prebuilt flutter_embedding_*.har files used by `flutter build hap`.
#
# Usage: FLUTTER_ROOT=/path/to/flutter bash scripts/apply_ohos_engine_patches.sh
# The build_ohos.sh script invokes this automatically.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER_ROOT="${FLUTTER_ROOT:-/private/tmp/archipelago-toolchains/flutter-ohos}"
PATCH="$ROOT/scripts/ohos_hcpp_touch_block.patch"
EMBED_REL="engine/src/flutter/shell/platform/ohos/flutter_embedding/flutter"
EMBED_FILES=(
  "src/main/ets/plugin/platform/PlatformViewsControllerHybrid.ets"
  "src/main/ets/view/DynamicView/dynamicView.ets"
)
MARKER="wrapper-touch-block"

if [[ ! -d "$FLUTTER_ROOT" ]]; then
  echo "apply_ohos_engine_patches: Flutter SDK not found: $FLUTTER_ROOT" >&2
  exit 1
fi

if [[ -d "$FLUTTER_ROOT/.git" ]]; then
  if git -C "$FLUTTER_ROOT" apply --reverse --check "$PATCH" >/dev/null 2>&1; then
    echo "[engine-patch] source already patched"
  elif git -C "$FLUTTER_ROOT" apply --check "$PATCH" >/dev/null 2>&1; then
    git -C "$FLUTTER_ROOT" apply "$PATCH"
    echo "[engine-patch] source patched"
  else
    echo "[engine-patch] patch does not apply; upstream source changed" >&2
    exit 1
  fi
else
  echo "[engine-patch] $FLUTTER_ROOT is not a git checkout; assuming source is already patched" >&2
fi

engine_cache="$FLUTTER_ROOT/bin/cache/artifacts/engine"
if [[ ! -d "$engine_cache" ]]; then
  echo "[engine-patch] engine artifacts not found: $engine_cache" >&2
  exit 1
fi

count=0
while IFS= read -r -d '' har; do
  tar -tzf "$har" 2>/dev/null | grep -q 'package/src/main/ets/plugin/platform/PlatformViewsControllerHybrid.ets$' || continue
  if tar -xzf "$har" -O 'package/src/main/ets/plugin/platform/PlatformViewsControllerHybrid.ets' 2>/dev/null | grep -q "$MARKER"; then
    continue
  fi
  tmp="$(mktemp -d)"
  tar -xzf "$har" -C "$tmp"
  for rel in "${EMBED_FILES[@]}"; do
    mkdir -p "$tmp/package/$(dirname "$rel")"
    cp "$FLUTTER_ROOT/$EMBED_REL/$rel" "$tmp/package/$rel"
  done
  [[ -f "$har.orig" ]] || cp "$har" "$har.orig"
  tar -czf "$har" -C "$tmp" package
  rm -rf "$tmp"
  count=$((count + 1))
  echo "[engine-patch] repacked ${har#"$FLUTTER_ROOT"/}"
done < <(find "$engine_cache" -name 'flutter_embedding_*.har' -print0)

echo "[engine-patch] done ($count HAR repacked)"
