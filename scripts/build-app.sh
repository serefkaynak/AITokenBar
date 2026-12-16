#!/usr/bin/env bash
# AITokenBar.app paketini üretir: ./scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Xcode kurulu değilse (yalnızca Command Line Tools) iki sorun çıkıyor:
#  1) Varsayılan (swiftbuild) derleme sistemi açılamıyor → klasik "native" sisteme düş.
#  2) macOS 27 SDK'sında @State bir makro ve SwiftUIMacros eklentisi CLT ile gelmiyor
#     → @State'in hâlâ property wrapper olduğu macOS 26 SDK'sına karşı derle.
BUILD_FLAGS=(-c release)
if [[ "$(xcode-select -p 2>/dev/null)" == */CommandLineTools ]]; then
  BUILD_FLAGS+=(--build-system native)
  CLT_SDK26="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
  if [[ -z "${SDKROOT:-}" && -d "$CLT_SDK26" ]]; then
    export SDKROOT="$CLT_SDK26"
  fi
fi

echo "▸ Release derleniyor…"
swift build "${BUILD_FLAGS[@]}"
BIN_DIR="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"

APP="dist/AITokenBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AITokenBar" "$APP/Contents/MacOS/AITokenBar"
cp Support/Info.plist "$APP/Contents/Info.plist"

echo "▸ Ad-hoc imzalanıyor…"
codesign --force --deep --sign - "$APP"

echo "✓ Hazır: $APP"
echo "  Çalıştır:  open $APP"
echo "  Kalıcı:    cp -R $APP /Applications/"
