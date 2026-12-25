# Read by setup.sh: takes everything away again that the setup has made, and asks before anything of yours goes.
# Only things by their name, never a whole folder that could hold something else.

gone() { # what stands in the list, files…
    local what="$1" any="" f; shift
    for f in "$@"; do if [[ -e "$f" || -L "$f" ]]; then rm -rf "${f:?}"; any=1; fi; done
    [[ -z "$any" ]] || echo "  $what"
}

delete_keychain_items() { # label, security args…
    local what="$1" n=0 i; shift
    for i in $(seq 20); do
        security delete-generic-password "$@" >/dev/null 2>&1 || break
        n=$((n + 1))
    done
    if security find-generic-password "$@" >/dev/null 2>&1; then
        echo "  could not remove all of $what from your Keychain (some are still there)"
    elif ((n > 0)); then
        echo "  $what$( ((n > 1)) && echo " ($n items)" || true )"
    fi
}

uninstall() {
    local answer="" everything="" keep="" drop_copies="" had_voice="" our_phonon="" phonon_cache="$HOME/Library/Application Support/PhononTTS/models" arg p v a
    [[ ! -d "$APP" || "$(id_of "$APP")" == "$APP_ID" ]] || stop "$APP has another id, \"$(id_of "$APP")\", so it isn't the one from this folder. Put its ids into mac/local.env if you want it gone."
    for arg in "$@"; do case "$arg" in
        --everything) everything=1;;
        --keep) keep=1;;
        --copies) drop_copies=1;;
    esac; done
    [[ -z "$everything" || -z "$keep" ]] || stop "use either --everything or --keep."
    [[ -z "$drop_copies" || -n "$everything" ]] || stop "--copies only goes with --everything."
    [[ -z "$everything" ]] || answer=y
    [[ -z "$keep" ]] || answer=n
    echo "This removes Understudy, its command, its entries in your agents' settings, the speech models, its signing certificate and what was built in $MAC."
    if [[ -z "$answer" ]]; then
        if [[ -t 0 ]]; then
            read -r -p "Go on? [y/N] " answer; [[ "$answer" == [yY]* ]] || stop "nothing was removed."
            echo "Your own things are: settings, the list of your tasks, transcripts of what you said, the logins you allowed, and your API key in the Keychain."
            read -r -p "Delete those too? This can't be undone. [y/N] " answer
        else echo "Your settings, tasks, transcripts, logins and API key stay. To delete them too: mac/setup.sh uninstall --everything"; answer=n; fi
    fi
    if [[ -n "$everything" && -z "$drop_copies" && -t 0 && -d "$DATA/Copies" ]]; then
        echo "Copies of your files before agents changed them are in $DATA/Copies:"
        (ls -A "$DATA/Copies" 2>/dev/null || echo "(cannot be listed)") | sed 's/^/  /'
        read -r -p "Delete those copies too? This can't be undone. [y/N] " a
        [[ "$a" != [yY]* ]] || drop_copies=1
    fi
    # A task that is running isn't ended.
    if [[ -x "$PROGRAM" ]]; then "$PROGRAM" idle || stop "Understudy is busy. Stop its tasks first."; fi
    if [[ -f "$DATA/lock" ]]; then
        for p in $(lsof -t "$DATA/lock" 2>/dev/null || true); do
            [[ "$(ps -o comm= -p "$p" 2>/dev/null || true)" != */understudy ]] || { kill "$p" 2>/dev/null || true; for v in $(seq 100); do kill -0 "$p" 2>/dev/null || break; sleep 0.1; done; }
        done
    fi
    [[ ! -d "$APP/Contents/Helpers/Voice.app" ]] || had_voice=1
    if [[ -f "$phonon_cache/bundle.json" ]]; then
        if [[ -f "$APP/Contents/Helpers/Voice.app/Contents/Resources/Models/bundle.json" ]] && cmp -s "$APP/Contents/Helpers/Voice.app/Contents/Resources/Models/bundle.json" "$phonon_cache/bundle.json"; then our_phonon=1
        elif [[ -f "$PHONON/bundle.json" ]] && cmp -s "$PHONON/bundle.json" "$phonon_cache/bundle.json"; then our_phonon=1; fi
    fi
    remove_agents
    echo "Removed:"
    if [[ "$(readlink "$COMMAND" 2>/dev/null)" == "$PROGRAM" ]]; then gone "the command" "$COMMAND"; rmdir "$HOME/.local/bin" "$HOME/.local" 2>/dev/null || true; fi
    # So that macOS doesn't keep a permission for an app that is gone.
    if [[ -z "$IS_TEST" && -d "$APP" ]]; then
        tccutil reset All "$APP_ID" >/dev/null 2>&1 || true
        [[ -z "$had_voice" ]] || tccutil reset All "$VOICE_ID" >/dev/null 2>&1 || true
    fi
    gone "$APP" "$APP"
    gone "the speech models" "$DATA/Models" "$MAC/models"
    gone "the certificate that was made here" "$SIGNING"
    gone "what was built" "$MAC/build" "$MAC/app/build" "$MAC/app/.build" "$MAC/voice/build" "$MAC/voice/.build" "$MAC/voice/VoiceEngine/.build" "$VENDOR/CTranscribe.xcframework" "$VENDOR/Shaders" \
        "$MAC/app/Sources/AgentCore/IdsLocal.swift" "$MAC/voice/Sources/TalkCore/IdsLocal.swift"
    if [[ "$answer" == [yY]* ]]; then
        gone "settings, tasks and logins" "$DATA/settings.json" "$DATA/tasks.json" "$DATA/spending.json" "$DATA/logins.json" "$DATA/shown.txt" "$DATA/Logins" "$DATA/Downloads" "$DATA/voice" "$DATA/voice.plist"
        gone "transcripts" "$DATA/Transcripts"
        [[ -z "$drop_copies" ]] || gone "copies of your files" "$DATA/Copies"
        if [[ -z "$IS_TEST" ]]; then
            if [[ -n "$had_voice" ]]; then
                gone "transcripts of what you said" "$HOME/Library/Application Support/Talk Back/Transcripts"
                rmdir "$HOME/Library/Application Support/Talk Back" 2>/dev/null || true
            fi
            delete_keychain_items "the API key in your Keychain ($APP_ID)" -s "$APP_ID" -a anthropic-api-key
            delete_keychain_items "the API key in your Keychain ($KEY_ITEM)" -s "$KEY_ITEM"
            [[ -z "$had_voice" ]] || delete_keychain_items "the API key in your Keychain ($VOICE_KEY_ITEM)" -s "$VOICE_KEY_ITEM"
            delete_keychain_items "the key for the saved logins" -s understudy-logins -a "$APP_ID"
            for v in "$APP_ID" ${had_voice:+"$VOICE_ID"}; do
                defaults delete "$v" >/dev/null 2>&1 || true
                gone "caches of $v" "$HOME/Library/Caches/$v" "$HOME/Library/HTTPStorages/$v" "$HOME/Library/WebKit/$v" "$HOME/Library/Saved Application State/$v.savedState"
            done
        fi
    fi
    gone "its locks" "$DATA/lock" "$DATA/understudy.sock" "$DATA/voice.sock"
    if [[ -d "$DATA/Copies" ]]; then
        echo "Kept copies of your files before agents changed them: $DATA/Copies"
        (ls -A "$DATA/Copies" 2>/dev/null || echo "(cannot be listed)") | sed 's/^/  /'
    fi
    [[ -z "$our_phonon" ]] || echo "Still there (compiled voice model cache): $phonon_cache"
    if [[ "$answer" == [yY]* && -z "$IS_TEST" && -z "$had_voice" ]]; then
        [[ ! -d "$HOME/Library/Application Support/Talk Back/Transcripts" ]] || echo "Still there (no Voice.app in the app): $HOME/Library/Application Support/Talk Back/Transcripts"
        ! security find-generic-password -s "$VOICE_KEY_ITEM" >/dev/null 2>&1 || echo "Still there (no Voice.app in the app): the voice API key in your Keychain ($VOICE_KEY_ITEM)"
    fi
    rmdir "$DATA" 2>/dev/null || true
    if [[ -d "$DATA" ]]; then echo "Still there: $DATA ($(ls -A "$DATA" 2>/dev/null | sed -n '1,5p' | tr '\n' ' '))"; fi
    echo "This folder is yours to delete: $(dirname "$MAC")"
    [[ ! -f "$MAC/local.env" ]] || echo "  with your settings for it in mac/local.env"
}
