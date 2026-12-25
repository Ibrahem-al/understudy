#!/bin/bash
# Adds the Dynamic Island (macOS 27.3) to a built app: the widget that draws it, what macOS needs to run its buttons,
# and a silent sound. It runs before the app is signed.
#   scripts/island.sh                              builds the app with the island (scripts/build.sh --island)
#   scripts/island.sh <app> <identity> <module>    what build.sh and Trial/build.sh call; <module> is the app's Swift module
set -euo pipefail
CDPATH= cd "$(dirname "$0")/.."
[[ $# -eq 0 ]] && exec scripts/build.sh --island
APP="$1" IDENTITY="$2" MODULE="$3"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
VERSION="$(xcrun --sdk macosx --show-sdk-version)"
[[ "$(printf '27.3\n%s\n' "$VERSION" | sort -V | head -1)" == 27.3 ]] || { echo "island: needs Xcode with the macOS 27.3 SDK, found $VERSION" >&2; exit 1; }
TOOLS="$(dirname "$(dirname "$(xcrun --sdk macosx --find swiftc)")")"
ARCH="$(uname -m)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutProviding","AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider"]' > "$WORK/protocols.json"

# compile <module> <oldest macOS> <out> <constants> <swiftc words and files…>
compile() {
    local module="$1" oldest="$2" out="$3" constants="$4"; shift 4
    xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -O -wmo -sdk "$SDK" -target "$ARCH-apple-macos$oldest" -module-name "$module" \
        -emit-const-values-path "$constants" -Xfrontend -const-gather-protocols-file -Xfrontend "$WORK/protocols.json" -o "$out" "$@"
}
# macOS finds a button's intent through this list in the bundle. Xcode writes it itself; `swift build` doesn't.
# metadata <module> <oldest macOS> <resources folder> <constants> <source files…>
metadata() {
    local module="$1" oldest="$2" into="$3" constants="$4"; shift 4
    printf '%s\n' "$@" > "$WORK/sources"
    echo "$constants" > "$WORK/constants"
    mkdir -p "$into"
    "$TOOLS/bin/appintentsmetadataprocessor" --output "$into" --toolchain-dir "$TOOLS/.." --module-name "$module" --sdk-root "$SDK" \
        --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" --platform-family macOS --deployment-target "$oldest" \
        --target-triple "$ARCH-apple-macos$oldest" --source-file-list "$WORK/sources" --swift-const-vals-list "$WORK/constants" --force > "$WORK/metadata.log" 2>&1 \
        || { cat "$WORK/metadata.log" >&2; exit 1; }
    grep -q IslandPress "$into/Metadata.appintents/extract.actionsdata" || { cat "$WORK/metadata.log" >&2; echo "island: the buttons' intent is missing from $into" >&2; exit 1; }
}

ID="$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")"
EXT="$APP/Contents/PlugIns/UnderstudyIsland.appex"
SHARED="$PWD/Sources/Understudy/IslandShared.swift" WIDGET="$PWD/Island/IslandWidget.swift"
rm -rf "$EXT"
mkdir -p "$EXT/Contents/MacOS" "$EXT/Contents/Resources" "$APP/Contents/Resources"
cp Island/Info.plist "$EXT/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$ID.island" "$EXT/Contents/Info.plist"
compile UnderstudyIsland 27.3 "$EXT/Contents/MacOS/UnderstudyIsland" "$WORK/widget.swiftconstvalues" \
    -application-extension -Xlinker -e -Xlinker _NSExtensionMain "$SHARED" "$WIDGET"
metadata UnderstudyIsland 27.3 "$EXT/Contents/Resources" "$WORK/widget.swiftconstvalues" "$SHARED" "$WIDGET"

# The app runs the buttons, so it needs the list too, under its own module's name.
oldest="$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")"
compile "$MODULE" "$oldest" "$WORK/shared.o" "$WORK/app.swiftconstvalues" -c "$SHARED"
metadata "$MODULE" "$oldest" "$APP/Contents/Resources" "$WORK/app.swiftconstvalues" "$SHARED"
plutil -replace NSSupportsLiveActivities -bool true "$APP/Contents/Info.plist"

# An alert opens the island, and it can't be made without a sound. So: a tenth of a second of nothing.
python3 -I -c 'import sys,wave; w=wave.open(sys.argv[1],"wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(8000); w.writeframes(bytes(1600))' "$APP/Contents/Resources/island-silent.wav"

# Signed by itself first; signing the app then seals it in.
codesign --force --options runtime --entitlements Island/Widget.entitlements --sign "$IDENTITY" "$EXT"
echo "Added the island to $APP"
