#!/usr/bin/env bash
set -euo pipefail

# Build an unsigned Android APK for release uploads. The project path contains non-ASCII characters, so
# mirror the same staging approach used for the HarmonyOS build.
# GRADLE_USER_HOME is kept on the user's cache so Android Gradle dependencies
# and the Gradle distribution can be reused across builds.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STAGE="/tmp/tomuch-android"
TOOLCHAINS="/private/tmp/archipelago-toolchains"
ANDROID_FLUTTER_SDK="${ANDROID_FLUTTER_SDK:-/private/tmp/flutter-android/flutter}"
ANDROID_SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
JAVA_HOME_ANDROID="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
USER_HOME="${HOME:?HOME is not set}"
BUILD_MODE="${BUILD_MODE:-release}"

export HOME="$TOOLCHAINS/home"
export PUB_CACHE="$TOOLCHAINS/pub-cache"
export XDG_CONFIG_HOME="$HOME/.config"
export PUB_HOSTED_URL="https://pub.flutter-io.cn"
export FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
export FLUTTER_SUPPRESS_ANALYTICS=true
export RUSTUP_HOME="$TOOLCHAINS/rustup"
export CARGO_HOME="$TOOLCHAINS/cargo"
export ANDROID_HOME="$ANDROID_SDK"
export ANDROID_SDK_ROOT="$ANDROID_SDK"
export JAVA_HOME="$JAVA_HOME_ANDROID"
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-$USER_HOME/.gradle}"
export PATH="$TOOLCHAINS/cargo/bin:$ANDROID_FLUTTER_SDK/bin:$ANDROID_SDK/platform-tools:$JAVA_HOME/bin:$PATH"

mkdir -p "$ROOT/artifacts"

rsync -a --delete \
  --exclude build \
  --exclude .dart_tool \
  --exclude oh_modules \
  --exclude .hvigor \
  --exclude .idea \
  --exclude .gradle \
  "$ROOT/apps/mobile/" "$STAGE/"

# The repository local.properties targets the OHOS Flutter fork. Android
# builds must point the generated Gradle project at the official Flutter SDK.
if [[ -f "$STAGE/android/local.properties" ]]; then
  sed -i "" "s#^flutter.sdk=.*#flutter.sdk=$ANDROID_FLUTTER_SDK#" "$STAGE/android/local.properties"
fi

# Remove the debug signingConfig from the staged Gradle project so the release
# APK stays unsigned and contains no signing material.
sed -i '' '/signingConfig = signingConfigs.getByName("debug")/d' "$STAGE/android/app/build.gradle.kts"

cd "$STAGE"
flutter pub get
if [[ "$BUILD_MODE" == "debug" ]]; then
  flutter build apk --debug --target-platform android-arm64
  OUTPUT="$STAGE/build/app/outputs/flutter-apk/app-debug.apk"
  FINAL="$ROOT/artifacts/tomuch-android-debug-unsigned.apk"
else
  flutter build apk --release --target-platform android-arm64
  OUTPUT="$(find "$STAGE/build/app/outputs/flutter-apk" -maxdepth 1 -name 'app-release*.apk' | head -1)"
  FINAL="$ROOT/artifacts/tomuch-android-release-unsigned.apk"
fi
if [[ -z "$OUTPUT" || ! -f "$OUTPUT" ]]; then
  echo "Unsigned APK not found under $STAGE/build/app/outputs/flutter-apk" >&2
  exit 2
fi
cp "$OUTPUT" "$FINAL"
echo "Built: $FINAL"

if [[ "${INSTALL:-0}" == "1" ]]; then
  echo "Unsigned APK cannot be installed directly; sign it first." >&2
  exit 2
fi
