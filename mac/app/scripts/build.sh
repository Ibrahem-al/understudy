#!/bin/bash
# Builds Understudy.app into ./build. --install also copies it to /Applications and opens it. The version before is kept in build/previous.
# --no-voice leaves the voice out. mac/setup.sh calls this; the ids and what it signs with come from ../scripts/common.sh.
# --island adds the Dynamic Island for macOS 27.3 (scripts/island.sh).
# --command puts `understudy` in ~/.local/bin, where every agent on this Mac finds it.
set -euo pipefail
CDPATH= cd "$(dirname "$0")/.."
APP="build/Understudy.app"
source ../scripts/common.sh
read_settings; choose_identity; write_ids

swift build -c release --product understudy -Xswiftc -DLOCAL_IDS ${JOBS:+-j "$JOBS"} # JOBS: how many cores
BIN="$(swift build -c release -Xswiftc -DLOCAL_IDS --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/understudy" "$APP/Contents/MacOS/understudy"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$APP_ID" "$APP/Contents/Info.plist"

# The voice lies inside it, with its own signature, so what the user allowed it stays valid. See VOICE.md.
VOICE="${VOICE_APP:-../voice/build/Voice.app}"
if [[ " $* " == *" --no-voice "* ]]; then
    :
elif [[ -d "$VOICE" ]]; then
    mkdir -p "$APP/Contents/Helpers"
    cp -cR "$VOICE" "$APP/Contents/Helpers/Voice.app"
    codesign --verify --strict "$APP/Contents/Helpers/Voice.app"
elif [[ " $* " == *" --install "* ]]; then
    echo "The voice is missing: $VOICE. Build it with ../voice/scripts/build.sh, or say --no-voice." && exit 1
fi

# Always the same certificate keeps the permissions macOS gave the app across rebuilds.
if [[ " $* " == *" --island "* ]]; then
    [[ "$SIGN_KIND" != self ]] || stop "the island needs a certificate from Apple."
    scripts/island.sh "$APP" "$SIGN_AS" understudy
fi
sign --entitlements Resources/Understudy.entitlements --identifier "$APP_ID" "$APP"
echo "Built $APP"

if [[ " $* " == *" --install "* ]]; then
    TO="$APPS/Understudy.app"
    "$APP/Contents/MacOS/understudy" idle # never ends a task that is running
    LOCK="$DATA/lock"
    if [[ -f "$LOCK" ]]; then # the running copy holds this file
        for p in $(lsof -t "$LOCK" 2>/dev/null || true); do
            if [[ "$(ps -o comm= -p "$p" 2>/dev/null || true)" == */understudy ]]; then
                kill "$p" 2>/dev/null || true
                while kill -0 "$p" 2>/dev/null; do sleep 0.1; done
            fi
        done
    fi
    if [[ -d "$TO" ]]; then # kept, to go back to
        rm -rf build/previous && mkdir -p build/previous && mv "$TO" build/previous/
    fi
    mkdir -p "$APPS" && cp -cR "$APP" "$TO"
    [[ -n "${UNDERSTUDY_HOME:-}" ]] || open -g "$TO" # a test copy isn't started
    echo "Installed to $TO"
fi
if [[ " $* " == *" --command "* ]]; then
    mkdir -p "$HOME/.local/bin"
    ln -sf "$APPS/Understudy.app/Contents/MacOS/understudy" "$HOME/.local/bin/understudy"
fi
