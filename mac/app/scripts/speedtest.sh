#!/bin/bash
# Builds the accuracy test and runs it, signed like the app and always under the same name. Unsigned, a page that uses WebCrypto would have macOS ask the
# user for their Keychain password after every build (this happened).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Speedtest
mkdir -p build/tools
cp "$(swift build -c release --show-bin-path)/Speedtest" build/tools/understudy-speedtest.new
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
[[ -n "$IDENTITY" ]] || { echo "no identity to sign with, so it can't run here"; exit 1; }
codesign --force --sign "$IDENTITY" --identifier dev.understudy.app.speedtest build/tools/understudy-speedtest.new 2>/dev/null
mv -f build/tools/understudy-speedtest.new build/tools/understudy-speedtest
exec build/tools/understudy-speedtest "$@"
