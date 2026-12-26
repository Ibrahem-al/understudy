#!/bin/bash
# Sets Understudy up on this Mac. Everything is built here, from this folder.
#   mac/setup.sh check             what is there, what is missing and what only you can do. Changes nothing
#   mac/setup.sh                   builds it, installs it and opens it. The same again updates it
#   mac/setup.sh build             only builds it
#   mac/setup.sh agents [--remove] connects Claude Code, Codex and others on this Mac to it, or takes that out again
#   mac/setup.sh uninstall         removes it, and asks before it deletes anything of yours (--everything: without asking, --copies: also Copies, --keep: keeps it)
# --no-voice, with check, build or alone: without talking, so without about 3.4 GB of speech models and without the whole of Xcode.
# mac/local.env holds settings for this Mac, see scripts/common.sh. JOBS=n: how many cores it may use.
set -euo pipefail
source "$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/scripts/common.sh"
source "$MAC/scripts/models.sh"
source "$MAC/scripts/agents.sh"

APP="$APPS/Understudy.app"
COMMAND="$HOME/.local/bin/understudy"
LOG="$MAC/build/setup.log"
IS_TEST="${UNDERSTUDY_HOME:-}${UNDERSTUDY_APPS:-}" # then nothing outside these two folders and $HOME is touched, also not the Keychain
MISSING=0

line() { printf '%-8s %-18s %s\n' "$1" "$2" "$3"; [[ "$1" != missing ]] || MISSING=1; }
at_least() { [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n | head -1)" == "$2" ]]; } # at_least 27.1 27
macos() { sw_vers -productVersion; }
sdk() { has_tools && xcrun --sdk macosx --show-sdk-version 2>/dev/null || true; }
has_tools() { xcode-select -p >/dev/null 2>&1; } # asked first: without them, xcrun and the like open a window
has_xcode() { has_tools && xcodebuild -version >/dev/null 2>&1; }
has_metal() { has_tools && xcrun --sdk macosx metal --version >/dev/null 2>&1; }
id_of() { plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null || true; }
# One that was pasted has the app's own name. $KEY_ITEM is one that was put there by hand, or pasted into an older version.
has_key() { [[ -z "$IS_TEST" ]] && { security find-generic-password -s "$APP_ID" -a anthropic-api-key >/dev/null 2>&1 || security find-generic-password -s "$KEY_ITEM" >/dev/null 2>&1; }; }
# What a running copy says: {"result":{"accessibility":true,…}}
ping() { [[ -S "$DATA/understudy.sock" ]] && printf '{"command":"ping","args":{},"who":""}\n' | nc -w 2 -U "$DATA/understudy.sock" 2>/dev/null | head -1; }

# Runs something long. What it prints goes to the log, and only its end is shown when it fails.
step() { # what it does, command…
    local began=$SECONDS from why
    printf '%s …\n' "$1"; echo "== $1" >> "$LOG"; from="$(wc -l < "$LOG")"
    if ! "${@:2}" >> "$LOG" 2>&1 </dev/null; then
        # Only what went wrong, without the colours. When nothing says so, the end of it.
        why="$(tail -n +$((from + 1)) "$LOG" | sed $'s/\x1b\\[[0-9;]*m//g')"
        { grep -E "error:|^Stopped:" <<<"$why" | grep -vE '^ *\||failed with a nonzero exit code' | sort -u | grep . || cat <<<"$why"; } | tail -12 | cut -c1-300 >&2
        echo "All of it: $LOG" >&2
        stop "\"$1\" didn't work."
    fi
    printf '  done (%d s)\n' $((SECONDS - began))
}

# Whether there will be a voice, and why not.
WITHOUT=""
choose_voice() {
    if [[ " $* " == *" --no-voice "* ]]; then WITHOUT="you said --no-voice"
    elif ! at_least "$(macos)" 27; then WITHOUT="it needs macOS 27"
    elif [[ "$SIGN_KIND" == none ]]; then WITHOUT="without a certificate the app can't tell its own voice from another program"
    fi
}

check() {
    local s v a
    choose_identity look; choose_voice "$@"
    echo "To build it"
    if at_least "$(macos)" 26; then line ok macOS "$(macos)"; else line missing macOS "$(macos). It needs macOS 26, and macOS 27 for talking."; fi
    if [[ "$(uname -m)" == arm64 ]]; then line ok "Apple silicon" ""; else line missing "Apple silicon" "this Mac has an Intel processor. It doesn't work here."; fi
    s="$(sdk)"
    if [[ -z "$s" ]]; then line missing "Developer tools" "run: xcode-select --install$([[ -n "$WITHOUT" ]] || echo ". For talking install Xcode 27 from the App Store instead")"
    elif ! at_least "$s" 27; then line missing "Developer tools" "they are for macOS $s. Update them to version 27 (System Settings, Software Update, or the App Store for Xcode)"
    else line ok "Developer tools" "for macOS $s"; fi
    v="$(df -g "$MAC" | awk 'NR==2 {print $4}')"; a=$([[ -n "$WITHOUT" ]] && echo 2 || { [[ "$BETTER_HEARING" == no ]] && echo 8 || echo 11; })
    if ((v >= a)); then line ok "Free space" "$v GB"; else line missing "Free space" "$v GB. It needs about $a GB while it builds"; fi
    if [[ "$SIGN_KIND" == none ]]; then line you Certificate "none, as mac/local.env says. macOS will forget what you allowed at every update"
    elif [[ "$SIGN_KIND" == self && -f "$SIGNING/certificate.pem" && ( ! -f "$SIGNING/signing.keychain-db" || -z "$(signing_password)" ) ]]; then
        line missing Certificate "the signing keychain in $SIGNING is missing or damaged. Move $SIGNING away and run mac/setup.sh again; macOS will ask for permissions once more"
    elif [[ -z "$SIGN_AS" ]]; then line ok Certificate "none from Apple, so the setup makes one that is only for this Mac"
    else line ok Certificate "$SIGN_WORDS"; fi

    echo; echo "Talking"
    if [[ -n "$WITHOUT" ]]; then line off Voice "$WITHOUT"
    else
        if ! has_xcode; then line missing Xcode "install Xcode 27 from the App Store, open it once, then run: sudo xcode-select -s /Applications/Xcode.app"
        elif ! has_metal; then line missing "Metal toolchain" "run: xcodebuild -downloadComponent MetalToolchain"
        else line ok Xcode "with its Metal toolchain"; fi
        if has_engine; then line ok "Speech engine" "built"; else line later "Speech engine" "the setup builds it"; fi
        if has_phonon && has_nemotron && [[ -n "$(parakeet)" ]]; then line ok "Speech models" "$(has_ps4 || echo "without PS4: people who talk at the same time are taken for one. ")$(has_cohere || echo "without Cohere Transcribe: it hears names less well$([[ "$BETTER_HEARING" == no ]] || echo ". The setup downloads it, 2.35 GB")")"
        else line later "Speech models" "the setup downloads what is missing, up to $([[ "$BETTER_HEARING" == no ]] && echo 1 || echo 3.4) GB"; fi
    fi

    echo; echo "Installed"
    if [[ ! -d "$APP" ]]; then line later Understudy "not yet. Run: mac/setup.sh$([[ " $* " != *" --no-voice "* ]] || echo " --no-voice")"; return; fi
    if [[ "$(id_of "$APP")" != "$APP_ID" ]]; then line missing Understudy "$APP has another id, \"$(id_of "$APP")\". See \"ids\" in docs/SETUP.md"
    elif ! codesign --verify --strict "$APP" 2>/dev/null; then line missing Understudy "$APP is damaged. Run mac/setup.sh again"
    else line ok Understudy "$APP$([[ -d "$APP/Contents/Helpers/Voice.app" ]] && echo ", with its voice" || echo ", without a voice")"; fi
    if [[ "$(readlink "$COMMAND" 2>/dev/null)" == "$PROGRAM" ]]; then line ok Command "understudy, in ~/.local/bin$([[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || echo ". That folder isn't in this shell's PATH")"
    else line later Command "not there. Run mac/setup.sh again: it puts \"understudy\" in ~/.local/bin"; fi
    v="$(ping || true)"
    if [[ -n "$v" ]]; then line ok Running "yes"; else line you Running "no. Open Understudy"; fi
    check_agents

    echo; echo "Only you can do these"
    if [[ -n "$IS_TEST" ]]; then line you "API key" "not looked at, because this is a test copy"
    elif has_key; then line ok "API key" "in your Keychain"
    else line you "API key" "open Understudy, then Settings, and paste it there. You make one at https://platform.claude.com. Without it only sites and apps open by name"; fi
    if [[ "$v" == *'"accessibility":true'* ]]; then line ok Accessibility "allowed"
    elif [[ -n "$v" ]]; then line you Accessibility "for steps in apps and for play and pause: System Settings, Privacy & Security, $(at_least "$(macos)" 27 && echo "Device Control and Data Access" || echo Accessibility), switch Understudy on"
    else line you Accessibility "can't be seen while Understudy isn't running"; fi
    line you Safari "for tasks in your own Safari: Safari's Settings, Developer, \"Allow JavaScript from Apple Events\", and press Allow when macOS asks. This can't be seen from here"
    [[ ! -d "$APP/Contents/Helpers/Voice.app" ]] || line you Microphone "in Understudy's window under Access choose Allow, and press Allow when macOS asks"
    [[ -d /Applications/Backstage.app ]] || line off "Hidden Mac apps" "they need Backstage, which isn't in this repo yet. Hidden web pages work without it"
}

need() { # what the build can't do without. Stops at the first thing that is missing
    choose_identity look; choose_voice "$@"
    at_least "$(macos)" 26 || stop "this Mac has macOS $(macos). Understudy needs macOS 26, and macOS 27 for talking."
    [[ "$(uname -m)" == arm64 ]] || stop "Understudy needs a Mac with Apple silicon."
    local s; s="$(sdk)"
    [[ -n "$s" ]] || stop "Apple's developer tools are missing. Run \"xcode-select --install\", press Install, and when that is done run this again."
    at_least "$s" 27 || stop "the developer tools are for macOS $s. Update them to version 27 and run this again."
    if [[ -z "$WITHOUT" ]]; then
        has_xcode || stop "talking needs Xcode. Install Xcode 27 from the App Store, open it once, and run \"sudo xcode-select -s /Applications/Xcode.app\". Or leave talking out: mac/setup.sh --no-voice"
        has_metal || stop "Xcode's Metal toolchain is missing. Run \"xcodebuild -downloadComponent MetalToolchain\". Or leave talking out: mac/setup.sh --no-voice"
    elif [[ " $* " != *" --no-voice "* ]]; then echo "Without the voice: $WITHOUT."; fi
}

build() { # words for app/scripts/build.sh
    mkdir -p "$MAC/build"; : > "$LOG"
    choose_identity
    case "$SIGN_KIND" in
    none) echo "Signing with nothing, as mac/local.env says. macOS will forget what you allowed at every update.";;
    *) echo "Signing with $SIGN_WORDS.";;
    esac
    if [[ -z "$WITHOUT" ]]; then
        get_models
        has_engine || step "Building the speech engine (once, a few minutes)" "$MAC/voice/scripts/build-engine.sh"
        step "Building the voice (the first time a few minutes)" "$MAC/voice/scripts/build.sh"
        step "Building the app (the first time a few minutes)" "$MAC/app/scripts/build.sh" "$@"
    else
        step "Building the app (the first time a few minutes)" "$MAC/app/scripts/build.sh" --no-voice "$@"
    fi
}

install() {
    local command=""
    [[ ! -d "$APP" || "$(id_of "$APP")" == "$APP_ID" ]] || stop "$APP is an Understudy with another id, \"$(id_of "$APP")\", and macOS would forget everything it was allowed. Put its ids into mac/local.env (see docs/SETUP.md), or remove it first."
    mkdir -p "$APPS" 2>/dev/null; [[ -w "$APPS" ]] || stop "you may not write to $APPS. Ask somebody who looks after this Mac."
    # Never over a command of the same name that belongs to something else.
    if [[ ! -e "$COMMAND" && ! -L "$COMMAND" ]] || [[ "$(readlink "$COMMAND" 2>/dev/null)" == */Understudy.app/Contents/MacOS/understudy ]]; then command=--command
    else echo "$COMMAND is something else already, so the command isn't put there."; fi
    build --install $command
    echo; echo "Understudy is in $APPS."
    [[ -n "$IS_TEST" ]] || has_key || echo "Now it needs your Anthropic API key: open Understudy, then Settings."
    echo "Connect your agents: mac/setup.sh agents. What else is left: mac/setup.sh check"
}

case "${1:-}" in -h|--help|help) sed -n '2,/^set /p' "${BASH_SOURCE[0]}" | sed -e '$d' -e 's/^# \{0,1\}//'; exit;; esac
what=install; [[ -z "${1:-}" || "$1" == -* ]] || { what="$1"; shift; }
for a in "$@"; do case "$what $a" in
    "install --no-voice"|"build --no-voice"|"check --no-voice"|"agents --remove"|"uninstall --everything"|"uninstall --copies"|"uninstall --keep") ;;
    *) stop "\"$a\" isn't known here. See: mac/setup.sh help";;
esac; done
[[ "$(uname)" == Darwin ]] || stop "this is for a Mac. For Windows see windows/."
[[ "$(id -u)" != 0 ]] || stop "run this as yourself, without sudo."
read_settings
case "$what" in
check) check "$@"; exit $MISSING;;
build) need "$@"; build; echo; echo "Built $MAC/app/build/Understudy.app";;
install) need "$@"; install;;
agents) if [[ "${1:-}" == --remove ]]; then remove_agents; else connect_agents; fi;;
uninstall) source "$MAC/scripts/uninstall.sh"; uninstall "$@";;
*) stop "\"$what\" isn't known here. See: mac/setup.sh help";;
esac
