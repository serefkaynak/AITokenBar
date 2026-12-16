#!/bin/bash
# README görsellerini örnek veriyle yeniden üretir: Support/screenshots/*.png
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Support/screenshots
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Support/Info.plist)
AITOKENBAR_PREVIEW_VERSION="$VERSION" SCREENSHOT_OUT="$PWD/Support/screenshots" ./scripts/test.sh
echo "✓ Hazır: Support/screenshots"
