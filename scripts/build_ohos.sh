#!/usr/bin/env bash
set -euo pipefail

# Build a signed HarmonyOS HAP for the Flutter app.
# Hvigor rejects project paths containing non-ASCII characters, so we build in
# an ASCII-only staging directory and copy the signed HAP back to artifacts/.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STAGE="/tmp/archipelago-mobile"
TOOLCHAINS="/private/tmp/archipelago-toolchains"
FLUTTER_SDK="$TOOLCHAINS/flutter-ohos"
DEVECO_SDK="/Applications/DevEco-Studio.app/Contents/sdk"
OHOS_NATIVE="$DEVECO_SDK/default/openharmony/native"

export HOME="$TOOLCHAINS/home"
export PUB_CACHE="$TOOLCHAINS/pub-cache"
export XDG_CONFIG_HOME="$HOME/.config"
export PUB_HOSTED_URL="https://pub.flutter-io.cn"
export FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
export FLUTTER_SUPPRESS_ANALYTICS=true
export DEVECO_SDK_HOME="$DEVECO_SDK"
export OHOS_SDK_HOME="$OHOS_NATIVE"
export RUSTUP_HOME="$TOOLCHAINS/rustup"
export CARGO_HOME="$TOOLCHAINS/cargo"
export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 17 2>/dev/null || true)}"
export PATH="$TOOLCHAINS/cargo/bin:$FLUTTER_SDK/bin:/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:/Applications/DevEco-Studio.app/Contents/tools/node/bin:$PATH"

mkdir -p "$HOME" "$PUB_CACHE" "$ROOT/artifacts"

FLUTTER_ROOT="$FLUTTER_SDK" bash "$ROOT/scripts/apply_ohos_engine_patches.sh"

rsync -a --delete \
  --exclude build \
  --exclude .dart_tool \
  --exclude oh_modules \
  --exclude .hvigor \
  --exclude .idea \
  "$ROOT/apps/mobile/" "$STAGE/"

# Embed the source revision in the HAP so release artifacts can be tied back
# to a commit even when the install package itself is not readable from hdc.
COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
WORKTREE_STATE="$(git -C "$ROOT" status --porcelain 2>/dev/null | head -1)"
mkdir -p "$STAGE/ohos/entry/src/main/resources/rawfile"
{
  echo "commit=$COMMIT"
  echo "built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "worktree=$([ -z "$WORKTREE_STATE" ] && echo clean || echo dirty)"
} > "$STAGE/ohos/entry/src/main/resources/rawfile/build-commit.txt"

MODE="${BUILD_MODE:-debug}"
case "$MODE" in
  debug)   FLUTTER_MODE="--debug";   OUTPUT="tomuch-debug.hap" ;;
  profile) FLUTTER_MODE="--profile --no-tree-shake-icons"; OUTPUT="tomuch-profile.hap" ;;
  release) FLUTTER_MODE="--release --no-tree-shake-icons"; OUTPUT="tomuch-release.hap" ;;
  *) echo "BUILD_MODE must be debug, profile or release" >&2; exit 2 ;;
esac

cd "$STAGE"
# Some Flutter OHOS builds omit flutter_native_arm64_v8a from the HAP deps;
# keep the runtime library in entry/libs and apply the reproducible 406-log
# suppression patch before packaging.
FLUTTER_LIB="$STAGE/ohos/entry/libs/arm64-v8a/libflutter.so"
if [[ ! -f "$FLUTTER_LIB" ]]; then
  mkdir -p "$(dirname "$FLUTTER_LIB")"
  tar -xOf "$FLUTTER_SDK/bin/cache/artifacts/engine/ohos-arm64-release/flutter.har" \
    package/libs/arm64-v8a/libflutter.so > "$FLUTTER_LIB"
fi
python3 "$ROOT/scripts/patch_ohos_engine_406.py" "$FLUTTER_LIB"

flutter pub get
flutter build hap $FLUTTER_MODE

HAP_SOURCE="$STAGE/build/ohos/hap/entry-default-signed.hap"
# A missing libflutter.so produces a HAP that builds but crashes at
# FlutterNapi.init ("Cannot read property nativeInit of undefined"). Guard it.
if ! unzip -l "$HAP_SOURCE" | grep "libs/arm64-v8a/libflutter.so" >/dev/null; then
  echo "ERROR: HAP is missing libs/arm64-v8a/libflutter.so" >&2
  exit 1
fi
cp "$HAP_SOURCE" "$ROOT/artifacts/$OUTPUT"
echo "Built: $ROOT/artifacts/$OUTPUT"

if [[ "${INSTALL:-0}" == "1" ]]; then
  HDC="$DEVECO_SDK/default/openharmony/toolchains/hdc"
  "$HDC" install -r "$ROOT/artifacts/$OUTPUT"
  "$HDC" shell aa start -a EntryAbility -b com.tomuch.tomuch
fi
