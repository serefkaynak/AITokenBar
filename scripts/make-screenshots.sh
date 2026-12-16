#!/bin/bash
# README görsellerini örnek veriyle yeniden üretir: Support/screenshots/*.png
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Support/screenshots
SCREENSHOT_OUT="$PWD/Support/screenshots" ./scripts/test.sh
echo "✓ Hazır: Support/screenshots"
