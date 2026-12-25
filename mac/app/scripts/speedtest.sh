#!/bin/bash
# Builds the accuracy test and runs it, signed like the app and always under the same name. Unsigned, a page that uses WebCrypto would have macOS ask the
# user for their Keychain password after every build (this happened).
set -euo pipefail
CDPATH= cd "$(dirname "$0")/.."
source ../scripts/common.sh
read_settings; choose_identity
[[ "$SIGN_KIND" != none ]] || stop "there is nothing to sign with, so it can't run here."
swift build -c release --product Speedtest
mkdir -p build/tools
cp "$(swift build -c release --show-bin-path)/Speedtest" build/tools/understudy-speedtest.new
sign --identifier "$APP_ID.speedtest" build/tools/understudy-speedtest.new 2>/dev/null
mv -f build/tools/understudy-speedtest.new build/tools/understudy-speedtest
exec build/tools/understudy-speedtest "$@"
