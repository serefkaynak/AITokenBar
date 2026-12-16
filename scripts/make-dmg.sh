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

echo "✓ Hazır: $DMG"
