#!/usr/bin/env bash
# Birim testlerini çalıştırır: ./scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Xcode kurulu değilse (yalnızca Command Line Tools) Swift Testing çerçevesinin yeri
# elle gösterilmeli; ayrıca build-app.sh'deki iki ayar burada da gerekli.
FLAGS=()
if [[ "$(xcode-select -p 2>/dev/null)" == */CommandLineTools ]]; then
  CLT="/Library/Developer/CommandLineTools"
  FW="$CLT/Library/Developer/Frameworks"
  FLAGS+=(--build-system native
          -Xswiftc -F -Xswiftc "$FW" -Xlinker -F -Xlinker "$FW"
          -Xlinker -rpath -Xlinker "$FW"
          -Xlinker -rpath -Xlinker "$CLT/Library/Developer/usr/lib")
  if [[ -z "${SDKROOT:-}" && -d "$CLT/SDKs/MacOSX26.sdk" ]]; then
    export SDKROOT="$CLT/SDKs/MacOSX26.sdk"
  fi
fi

swift test "${FLAGS[@]}"
