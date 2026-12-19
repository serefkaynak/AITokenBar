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

# Evrensel ikili: Apple Silicon + Intel. Her mimari ayrı derlenir, sonra lipo ile birleştirilir.
APP="dist/AITokenBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

BINS=()
for ARCH in arm64 x86_64; do
  echo "▸ Release derleniyor ($ARCH)…"
  swift build "${BUILD_FLAGS[@]}" --arch "$ARCH"
  BINS+=("$(swift build "${BUILD_FLAGS[@]}" --arch "$ARCH" --show-bin-path)/AITokenBar")
done
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/AITokenBar"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Proje iCloud ile eşitlenen bir klasördeyse macOS pakete com.apple.FinderInfo ekler; imzalama bunu reddeder.
# Öznitelik temizlendikten hemen sonra yeniden eklenebildiği için imzalama birkaç kez denenir.
sign() {
  local attempt
  for attempt in 1 2 3 4 5; do
    xattr -cr "$APP"
    if codesign "$@" "$APP"; then return 0; fi
    echo "  imzalama başarısız (deneme $attempt/5), yeniden deneniyor…" >&2
    sleep 1
  done
  return 1
}
# Anahtar Zinciri'nde "Developer ID Application" kimliği varsa onunla (hardened runtime, zaman damgası)
# imzalanır; yoksa (ör. CI) ad-hoc. Elle seçmek için: SIGN_IDENTITY="…" ya da SIGN_IDENTITY=- (ad-hoc).
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
  echo "▸ Developer ID ile imzalanıyor…"
  sign --force --options runtime --timestamp \
    --entitlements Support/AITokenBar.entitlements --sign "$IDENTITY"
else
  echo "▸ Ad-hoc imzalanıyor…"
  sign --force --deep --sign -
fi

echo "✓ Hazır: $APP"
echo "  Çalıştır:  open $APP"
echo "  Kalıcı:    cp -R $APP /Applications/"
