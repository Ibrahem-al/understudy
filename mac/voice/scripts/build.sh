#!/bin/bash
# OUT=folder puts them there instead of into build/. Builds "build/Talk Back.app" and "build/Voice.app", the same program as the voice inside Understudy. It needs the voice model in ../models/phonon/phonon-31m-en (see the README).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${OUT:-build}"; APP="$OUT/Talk Back.app"; FLAGS=()
# MIC_TESTS=1 builds only "build/Microphone tests.app", with the test modes that open the real microphone. Delete it after the test: any program could use them.
if [[ "${MIC_TESTS:-}" = 1 ]]; then APP="$OUT/Microphone tests.app"; FLAGS=(-Xswiftc -DMIC_TESTS --scratch-path .build/mic-tests); fi
MODELS=../models/phonon/phonon-31m-en; SPEAKERS=../models/speakers
[[ -f "$MODELS/bundle.json" ]] || { echo "The voice model is missing: $MODELS"; exit 1; }
[[ -f "$SPEAKERS/Nemotron-3-Diarization-Q8_0.gguf" ]] || { echo "The speaker models are missing: $SPEAKERS"; exit 1; }
swift build -c release --arch arm64 --product TalkBack -j "${JOBS:-3}" -Xswiftc -num-threads -Xswiftc "${JOBS:-3}" ${FLAGS[@]+"${FLAGS[@]}"}
swift build --package-path VoiceEngine -c release --arch arm64 -j "${JOBS:-3}"
BIN="$(swift build -c release --arch arm64 --show-bin-path ${FLAGS[@]+"${FLAGS[@]}"})"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
strip -x "$BIN/TalkBack" -o "$APP/Contents/MacOS/TalkBack"
strip -x "$(swift build --package-path VoiceEngine -c release --arch arm64 --show-bin-path)/VoiceEngine" -o "$APP/Contents/MacOS/VoiceEngine"
cp VoiceEngine/Vendor/Shaders/*.metallib Resources/ThirdPartyNotices.txt "$APP/Contents/Resources/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -c -R "$MODELS" "$APP/Contents/Resources/Models"
mkdir "$APP/Contents/Resources/Speakers"; cp -c -R "$SPEAKERS"/{Nemotron-3-Diarization-Q8_0.gguf,PS4Separator4s.mlmodelc,PS4Voice.mlmodelc} "$APP/Contents/Resources/Speakers/"
# A fixed identity keeps the microphone permission and the saved key across rebuilds.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
codesign --force --options runtime --sign "${IDENTITY:--}" --identifier dev.understudy.voice.voiceengine --timestamp=none "$APP/Contents/MacOS/VoiceEngine"
# The app starts only this very VoiceEngine (Child.swift).
CODE="$(codesign -dvvv "$APP/Contents/MacOS/VoiceEngine" 2>&1 | sed -n 's/^CDHash=//p')"; [[ ${#CODE} = 40 ]]; plutil -insert VoiceEngineCode -string "$CODE" "$APP/Contents/Info.plist"
codesign --force --options runtime --entitlements Resources/TalkBack.entitlements --sign "${IDENTITY:--}" --identifier dev.understudy.voice --timestamp=none "$APP"
codesign --verify --strict "$APP" && echo "Built $APP"
[[ "${MIC_TESTS:-}" = 1 ]] && exit

# The voice inside Understudy goes by that name. Everything else, also the bundle id and the signature, stays, so that the permissions, the settings and the saved key carry over.
V="$OUT/Voice.app"; rm -rf "$V"; cp -c -R "$APP" "$V"
for k in CFBundleName CFBundleDisplayName; do plutil -replace $k -string Understudy "$V/Contents/Info.plist"; done
plutil -replace UnderstudyVoice -integer 4 "$V/Contents/Info.plist"
plutil -replace NSMicrophoneUsageDescription -string "Understudy listens while a conversation is on, so you can talk to it. Your voice stays on this Mac." "$V/Contents/Info.plist"
plutil -replace NSSpeechRecognitionUsageDescription -string "Understudy turns what you say into words, on this Mac." "$V/Contents/Info.plist"
codesign --force --options runtime --entitlements Resources/TalkBack.entitlements --sign "${IDENTITY:--}" --identifier dev.understudy.voice --timestamp=none "$V"
codesign --verify --strict "$V" && echo "Built $V"
