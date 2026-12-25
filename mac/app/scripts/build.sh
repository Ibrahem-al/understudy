#!/bin/bash
# Builds Understudy.app into ./build. --install also copies it to /Applications and opens it. The version before is kept in build/previous.
# --island adds the Dynamic Island for macOS 27.3 (scripts/island.sh).
# --command puts `understudy` in ~/.local/bin, where every agent on this Mac finds it.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/Understudy.app"

swift build -c release --product understudy ${JOBS:+-j "$JOBS"} # JOBS: how many cores
BIN="$(swift build -c release --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/understudy" "$APP/Contents/MacOS/understudy"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# The voice lies inside it, with its own signature, so what the user allowed it stays valid. See VOICE.md.
VOICE="${VOICE_APP:-../voice/build/Voice.app}"
if [[ -d "$VOICE" ]]; then
    mkdir -p "$APP/Contents/Helpers"
    cp -cR "$VOICE" "$APP/Contents/Helpers/Voice.app"
    codesign --verify --strict "$APP/Contents/Helpers/Voice.app"
elif [[ " $* " == *" --install "* ]]; then
    echo "The voice is missing: $VOICE" && exit 1
fi

# A real identity keeps the permissions macOS gave the app across rebuilds.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
[[ " $* " == *" --island "* ]] && scripts/island.sh "$APP" "${IDENTITY:--}" understudy
codesign --force --options runtime --entitlements Resources/Understudy.entitlements --sign "${IDENTITY:--}" --identifier dev.understudy.app "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    "$APP/Contents/MacOS/understudy" idle # never ends a task that is running
    LOCK="$HOME/Library/Application Support/Understudy/lock"
    if [[ -f "$LOCK" ]]; then # the running copy holds this file
        for p in $(lsof -t "$LOCK" 2>/dev/null || true); do
            [[ "$(ps -o comm= -p "$p")" == */understudy ]] && kill "$p" && while kill -0 "$p" 2>/dev/null; do sleep 0.1; done
        done
    fi
    if [[ -d /Applications/Understudy.app ]]; then # kept, to go back to
        rm -rf build/previous && mkdir -p build/previous && mv /Applications/Understudy.app build/previous/
    fi
    cp -R "$APP" /Applications/Understudy.app
    open -g /Applications/Understudy.app
    echo "Installed to /Applications/Understudy.app"
fi
if [[ " $* " == *" --command "* ]]; then
    mkdir -p "$HOME/.local/bin"
    ln -sf /Applications/Understudy.app/Contents/MacOS/understudy "$HOME/.local/bin/understudy"
fi
