#!/usr/bin/env bash
# AITokenBar.dmg üretir (önce .app'i derler): ./scripts/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

APP="dist/AITokenBar.app"
DMG="dist/AITokenBar.dmg"
VOLNAME="AI Token Bar"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

echo "▸ DMG hazırlanıyor…"
cp -R "$APP" "$STAGE/"
# Proje iCloud/Dosya Sağlayıcı ile eşitlenen bir klasördeyse (ör. Masaüstü) macOS .app'e
# com.apple.FinderInfo ekler ve katı imza doğrulaması bozulur. DMG'ye giren kopyayı temizle.
xattr -cr "$STAGE/AITokenBar.app"
codesign --verify --deep --strict "$STAGE/AITokenBar.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "$VOLNAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

# Developer ID ile imzalıysa DMG de imzalanır; "AITokenBar" adlı notarytool profili kayıtlıysa
# (xcrun notarytool store-credentials AITokenBar …) Apple onayı alınıp DMG'ye işlenir.
IDENTITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' | head -1)"
PROFILE="${NOTARY_PROFILE:-AITokenBar}"
if [[ -n "$IDENTITY" ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
  if xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    echo "▸ Apple onayına gönderiliyor (birkaç dakika sürebilir)…"
    xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
    xcrun stapler staple "$DMG"
    echo "✓ Apple onaylı"
  else
    echo "! notarytool profili \"$PROFILE\" yok: DMG imzalı ama Apple onaysız."
  fi
fi

echo "✓ Hazır: $DMG"
