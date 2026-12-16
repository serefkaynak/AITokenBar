#!/usr/bin/env bash
# Uygulama ikonunu yeniden üretir: Support/AppIcon.icns ve Support/icon.png
set -euo pipefail
cd "$(dirname "$0")/.."

CLT_SDK26="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
if [[ "$(xcode-select -p 2>/dev/null)" == */CommandLineTools && -z "${SDKROOT:-}" && -d "$CLT_SDK26" ]]; then
  export SDKROOT="$CLT_SDK26"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swift scripts/make-icon.swift "$WORK/icon.png"

SET="$WORK/AppIcon.iconset"
mkdir "$SET"
for S in 16 32 128 256 512; do
  sips -z "$S" "$S" "$WORK/icon.png" --out "$SET/icon_${S}x${S}.png" >/dev/null
  sips -z "$((S * 2))" "$((S * 2))" "$WORK/icon.png" --out "$SET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Support/AppIcon.icns
sips -z 256 256 "$WORK/icon.png" --out Support/icon.png >/dev/null
echo "✓ Support/AppIcon.icns, Support/icon.png"
