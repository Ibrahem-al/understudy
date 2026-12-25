#!/bin/bash
# Goes the whole way of mac/setup.sh with a home folder and an app folder of its own: check, install, ask the app something, check, connect made-up agents, uninstall,
# and nothing may be left. It touches nothing else on this Mac, and shows nothing.
#   mac/scripts/test.sh            unit tests + full setup without the voice
#   mac/scripts/test.sh --voice    unit tests + full setup with the voice (about 1 GB of downloads)
#   mac/scripts/test.sh --unit     only the unit tests (no build, no keychain)
set -euo pipefail
MAC="$(CDPATH= cd "$(dirname "$0")/.." && pwd)"
NO_VOICE=--no-voice; [[ "${1:-}" != --voice ]] || NO_VOICE=""
T="$(mktemp -d)"; H="$T/home"; SERVER=""
trap '[[ -z "$SERVER" ]] || kill "$SERVER" 2>/dev/null || true; rm -rf "${T:?}"' EXIT
fail() { echo "FAILED: $*" >&2; exit 1; }
# CFFIXED_USER_HOME: what macOS's own code takes for the home folder.
# With ENDS it takes the place of its shell, so that ending the one ends the other.
run() { ${ENDS:+exec} env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=en_US.UTF-8 TMPDIR="$T" ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} ${JOBS:+JOBS="$JOBS"} HOME="$H" CFFIXED_USER_HOME="$H" UNDERSTUDY_APPS="$T/apps" UNDERSTUDY_HOME="$T/data" "$@"; }
setup() { echo; echo "\$ mac/setup.sh $*"; run "$MAC/setup.sh" "$@"; }
has() { grep -qE -- "$1" "$T/out" || fail "it doesn't say: $1"; }

# Fast, isolated checks of edge cases in agents.sh, entry.js, uninstall.sh, models.sh, common.sh and build-engine.sh.
unit_tests() {
    echo "Running setup unit tests …"
    local U="$T/unit"
    local UH="$U/home" UA="$U/apps" UD="$U/data" P="$U/apps/Understudy.app/Contents/MacOS/understudy"
    mkdir -p "$UH" "$UA/Understudy.app/Contents/MacOS" "$UD" "$U/bin"
    printf '#!/bin/sh\nexit 0\n' > "$P"; chmod +x "$P"
    printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.understudy.app</string></dict></plist>\n' > "$UA/Understudy.app/Contents/Info.plist"
    local uenv=(env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=en_US.UTF-8 TMPDIR="$U" HOME="$UH" CFFIXED_USER_HOME="$UH" UNDERSTUDY_APPS="$UA" UNDERSTUDY_HOME="$UD")

    # Keep backup copy when a tool's own command changed comments, delete only when byte-for-byte equal.
    mkdir -p "$UH/.gemini/config" "$U/agybin"
    printf '{\n  // user comment\n  "mcpServers": {}\n}\n' > "$UH/.gemini/config/mcp_config.json"
    cat > "$U/agybin/agy" <<'EOF'
#!/bin/sh
f="$HOME/.gemini/config/mcp_config.json"
if [ "$1 $2" = "mcp add" ]; then printf '{"mcpServers":{"understudy":{"command":"%s","args":["mcp"]}}}\n' "$5" > "$f"
elif [ "$1 $2" = "mcp remove" ]; then printf '{"mcpServers":{}}\n' > "$f"
fi
EOF
    chmod +x "$U/agybin/agy"
    env -i PATH="$U/agybin:/usr/bin:/bin:/usr/sbin:/sbin" LANG=en_US.UTF-8 TMPDIR="$U" HOME="$UH" CFFIXED_USER_HOME="$UH" UNDERSTUDY_APPS="$UA" UNDERSTUDY_HOME="$UD" "$MAC/setup.sh" agents > "$U/out"
    [[ -f "$UH/.gemini/config/mcp_config.json.before-understudy" ]] || fail "1: backup not created"
    env -i PATH="$U/agybin:/usr/bin:/bin:/usr/sbin:/sbin" LANG=en_US.UTF-8 TMPDIR="$U" HOME="$UH" CFFIXED_USER_HOME="$UH" UNDERSTUDY_APPS="$UA" UNDERSTUDY_HOME="$UD" "$MAC/setup.sh" agents --remove > "$U/out"
    [[ -f "$UH/.gemini/config/mcp_config.json.before-understudy" ]] || fail "1: differing backup was deleted"
    grep -q 'mcp_config.json.before-understudy' "$U/out" || fail "1: kept backup path not printed"
    rm -rf "$UH/.gemini"

    # Codex without its command: inline/table mcp_servers untouched, CRLF handled cleanly, comments ignored.
    mkdir -p "$UH/.codex"
    printf 'mcp_servers = { other = { command = "y" } }\n' > "$UH/.codex/config.toml"
    cp "$UH/.codex/config.toml" "$U/orig"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    cmp -s "$U/orig" "$UH/.codex/config.toml" || fail "2a: inline mcp_servers was modified"
    [[ ! -e "$UH/.codex/config.toml.before-understudy" ]] || fail "2a: backup created when untouched"
    grep -q '\[mcp_servers\.understudy\]' "$U/out" || fail "2a: hand-edit lines not printed"

    printf '[mcp_servers]\nunderstudy = { command = "y" }\n' > "$UH/.codex/config.toml"
    cp "$UH/.codex/config.toml" "$U/orig"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    cmp -s "$U/orig" "$UH/.codex/config.toml" || fail "2b: bare [mcp_servers] was modified"
    [[ ! -e "$UH/.codex/config.toml.before-understudy" ]] || fail "2b: backup created for bare [mcp_servers]"

    printf '# mcp_servers = {}\r\nmodel = "x"\r\n\r\n[mcp_servers.other]\r\ncommand = "y"\r\n' > "$UH/.codex/config.toml"
    cp "$UH/.codex/config.toml" "$U/orig"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    grep -qE '^ok +Codex +connected' "$U/out" || fail "2c: CRLF codex did not connect"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    grep -qE '^ok +Codex +was connected already' "$U/out" || fail "2c: CRLF codex added second table"
    "${uenv[@]}" "$MAC/setup.sh" agents --remove > "$U/out"
    cmp -s "$U/orig" "$UH/.codex/config.toml" || fail "2c: CRLF codex round-trip failed"
    [[ ! -e "$UH/.codex/config.toml.before-understudy" ]] || fail "2c: identical backup not deleted"

    # Atomic rewrite: follow symlink, preserve mode, detect concurrent edit, refuse broken symlink both ways.
    mkdir -p "$UH/.cursor"
    printf '{"mcpServers":{}}\n' > "$U/cursor-real.json"
    chmod 600 "$U/cursor-real.json"
    local ino1; ino1="$(stat -f %i "$U/cursor-real.json")"
    ln -s "$U/cursor-real.json" "$UH/.cursor/mcp.json"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    [[ -L "$UH/.cursor/mcp.json" ]] || fail "3a: symlink was replaced"
    [[ "$(stat -f '%Mp%Lp' "$U/cursor-real.json")" == 0600 ]] || fail "3a: permissions changed"
    [[ "$(stat -f %i "$U/cursor-real.json")" != "$ino1" ]] || fail "3a: overwritten in place instead of atomic mv"
    "${uenv[@]}" "$MAC/setup.sh" agents --remove > "$U/out"
    [[ -L "$UH/.cursor/mcp.json" && "$(stat -f '%Mp%Lp' "$U/cursor-real.json")" == 0600 ]] || fail "3a: symlink or mode lost on remove"

    # Concurrent edit check in rewrite().
    (
        set -euo pipefail
        source "$MAC/scripts/common.sh"
        source "$MAC/scripts/agents.sh"
        FILE="$U/race.json"; BACKUP=""
        printf '{"a":1}\n' > "$FILE"
        cp "$FILE" "$U/snap.json"
        printf '{"a":2}\n' > "$FILE" # changed after read
        printf '{"a":1,"b":2}\n' > "$U/new.json"
        if rewrite "$U/new.json" put "$U/snap.json" 0 >/dev/null 2>&1; then exit 1; fi
        grep -q '"a":2' "$FILE"
    ) || fail "3b: concurrent edit was overwritten"

    # Broken symlink in both directions.
    rm -f "$UH/.cursor/mcp.json" "$UH/.cursor/mcp.json.before-understudy"*
    ln -s "$U/does-not-exist.json" "$UH/.cursor/mcp.json"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    [[ -L "$UH/.cursor/mcp.json" && ! -e "$U/does-not-exist.json" ]] || fail "3c: broken symlink touched on put"
    grep -q 'leads nowhere' "$U/out" || fail "3c: broken symlink not reported on put"
    "${uenv[@]}" "$MAC/setup.sh" agents --remove > "$U/out"
    [[ -L "$UH/.cursor/mcp.json" && ! -e "$U/does-not-exist.json" ]] || fail "3c: broken symlink touched on remove"
    grep -q 'leads nowhere' "$U/out" || fail "3c: broken symlink not reported on remove"
    rm -rf "$UH/.cursor"

    # Removing our entry preserves user comments in JSONC and Codex TOML.
    printf '{\n  "servers": {\n    "other": { "url": "https://example.com" }, // keep inline\n    // keep before\n    "understudy": { "command": "%s", "args": ["mcp"] }\n  }\n}\n' "$P" > "$U/comments.json"
    osascript -l JavaScript "$MAC/scripts/entry.js" remove "$U/comments.json" servers understudy > "$U/comments-out.json"
    grep -q '// keep inline' "$U/comments-out.json" && grep -q '// keep before' "$U/comments-out.json" || fail "4a: JSONC comments lost"
    ! grep -q 'understudy' "$U/comments-out.json" || fail "4a: JSONC entry not removed"

    printf 'model = "x"\n\n[mcp_servers.understudy]\ncommand = "%s"\nargs = ["mcp"]\n\n# keep codex comment\n[mcp_servers.other]\ncommand = "y"\n' "$P" > "$UH/.codex/config.toml"
    "${uenv[@]}" "$MAC/setup.sh" agents --remove > "$U/out"
    grep -q '# keep codex comment' "$UH/.codex/config.toml" && grep -q '\[mcp_servers\.other\]' "$UH/.codex/config.toml" || fail "4b: Codex comment lost"
    ! grep -q 'understudy' "$UH/.codex/config.toml" || fail "4b: Codex entry not removed"

    # Codex remove when our entry was all there was: file we created goes, pre-existing empty file stays empty.
    rm -f "$UH/.codex/config.toml"*
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    [[ -f "$UH/.codex/config.toml" ]] || fail "5a: codex config not created"
    "${uenv[@]}" "$MAC/setup.sh" agents --remove > "$U/out"
    [[ ! -e "$UH/.codex/config.toml" ]] || fail "5a: codex config we created was not removed"

    : > "$UH/.codex/config.toml"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    "${uenv[@]}" "$MAC/setup.sh" agents --remove > "$U/out"
    [[ -f "$UH/.codex/config.toml" && ! -s "$UH/.codex/config.toml" ]] || fail "5b: pre-existing empty codex config did not stay empty"
    [[ ! -e "$UH/.codex/config.toml.before-understudy" ]] || fail "5b: empty backup not cleaned up"
    rm -rf "$UH/.codex"

    # OpenCode without its command checks mcp.servers via entry.js; Claude Code without its command makes no copy.
    mkdir -p "$UH/.config/opencode" "$UH/.claude"
    printf '{ "note": "\\"servers\\"", "mcp": { "other": { "type": "remote", "url": "https://example.com" } } }\n' > "$UH/.config/opencode/opencode.json"
    printf '{"other": true}\n' > "$UH/.claude.json"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    [[ "$(osascript -l JavaScript "$MAC/scripts/entry.js" get "$UH/.config/opencode/opencode.json" mcp understudy)" == "$P" ]] || fail "13a: OpenCode misclassified as v2"
    [[ ! -e "$UH/.claude.json.before-understudy" ]] || fail "13b: Claude Code created copy when command missing"
    rm -rf "$UH/.config/opencode" "$UH/.claude" "$UH/.claude.json"

    mkdir -p "$UH/.config/opencode"
    printf '{ "mcp": { "servers": { "other": { "type": "remote", "url": "https://example.com" } } } }\n' > "$UH/.config/opencode/opencode.json"
    "${uenv[@]}" "$MAC/setup.sh" agents > "$U/out"
    [[ "$(osascript -l JavaScript "$MAC/scripts/entry.js" get "$UH/.config/opencode/opencode.json" mcp servers understudy)" == "$P" ]] || fail "13a: OpenCode v2 not detected"
    rm -rf "$UH/.config/opencode"

    # uninstall keeps Copies unless --everything --copies (or --everything with yes to its own question); --copies alone is rejected.
    mkdir -p "$UD/Copies"
    echo "important" > "$UD/Copies/user-file.txt"
    if "${uenv[@]}" "$MAC/setup.sh" uninstall --copies </dev/null > "$U/out" 2>&1; then fail "6: --copies accepted without --everything"; fi
    [[ -f "$UD/Copies/user-file.txt" ]] || fail "6: Copies deleted on rejected flag"
    "${uenv[@]}" "$MAC/setup.sh" uninstall --everything </dev/null > "$U/out"
    [[ -f "$UD/Copies/user-file.txt" ]] || fail "6: uninstall --everything deleted Copies"
    grep -q "$UD/Copies" "$U/out" && grep -q 'user-file.txt' "$U/out" || fail "6: kept Copies not printed"
    "${uenv[@]}" "$MAC/setup.sh" uninstall --everything --copies </dev/null > "$U/out"
    [[ ! -e "$UD/Copies" ]] || fail "6: uninstall --everything --copies did not remove Copies"

    # uninstall: exited process race, Voice.app guard, and repeated Keychain deletion with reporting.
    mkdir -p "$U/fakebin" "$UH/Library/Application Support/Talk Back/Transcripts" "$UA/Understudy.app/Contents/MacOS" "$UD"
    printf '#!/bin/sh\nexit 0\n' > "$P"; chmod +x "$P"
    printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.understudy.app</string></dict></plist>\n' > "$UA/Understudy.app/Contents/Info.plist"
    echo "transcript" > "$UH/Library/Application Support/Talk Back/Transcripts/t.txt"
    : > "$UD/lock"
    cat > "$U/fakebin/lsof" <<'EOF'
#!/bin/sh
echo 999999
EOF
    cat > "$U/fakebin/tccutil" <<EOF
#!/bin/sh
echo "\$*" >> "$U/tcc.log"
EOF
    cat > "$U/fakebin/defaults" <<'EOF'
#!/bin/sh
exit 0
EOF
    cat > "$U/fakebin/security" <<EOF
#!/bin/sh
cmd="\$1"; shift
svc=""
while [ \$# -gt 0 ]; do
    if [ "\$1" = "-s" ]; then svc="\$2"; shift 2; else shift; fi
done
f="$U/kc-\$svc"
n=\$(cat "\$f" 2>/dev/null || echo 0)
if [ "\$cmd" = "delete-generic-password" ]; then
    [ "\$svc" = "stuck-svc" ] && exit 1
    [ "\$n" -gt 0 ] || exit 44
    echo \$((n - 1)) > "\$f"
    exit 0
elif [ "\$cmd" = "find-generic-password" ]; then
    [ "\$n" -gt 0 ] && exit 0 || exit 44
fi
exit 0
EOF
    chmod +x "$U/fakebin/"*
    echo 2 > "$U/kc-understudy-anthropic"
    echo 1 > "$U/kc-stuck-svc"
    # Run uninstall with IS_TEST="" inside an isolated subshell using only fakebin for tccutil/security/defaults/lsof.
    (
        set -euo pipefail
        export PATH="$U/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" HOME="$UH" UNDERSTUDY_APPS="$UA" UNDERSTUDY_HOME="$UD"
        source "$MAC/scripts/common.sh"
        source "$MAC/scripts/models.sh"
        source "$MAC/scripts/agents.sh"
        source "$MAC/scripts/uninstall.sh"
        read_settings
        APP="$UA/Understudy.app"; COMMAND="$UH/.local/bin/understudy"; IS_TEST=""
        id_of() { plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null || true; }
        line() { printf '%-8s %-18s %s\n' "$1" "$2" "$3"; }
        uninstall --everything > "$U/u7.out"
        delete_keychain_items "stuck item" -s stuck-svc >> "$U/u7.out"
    ) || fail "7/8: uninstall failed on dead pid or keychain test"
    [[ "$(cat "$U/kc-understudy-anthropic")" == 0 ]] || fail "8: second keychain item left behind"
    grep -q '(2 items)' "$U/u7.out" || fail "8: did not report 2 deleted items"
    grep -q 'still there' "$U/u7.out" || fail "8: did not report remaining keychain item"
    grep -q 'reset All dev.understudy.app' "$U/tcc.log" || fail "7: app TCC not reset"
    ! grep -q 'dev.understudy.voice' "$U/tcc.log" || fail "7: voice TCC reset without Voice.app"
    [[ -f "$UH/Library/Application Support/Talk Back/Transcripts/t.txt" ]] || fail "7: Talk Back transcripts deleted without Voice.app"

    # Now with Voice.app present: voice TCC and transcripts SHOULD be removed.
    mkdir -p "$UA/Understudy.app/Contents/Helpers/Voice.app" "$UA/Understudy.app/Contents/MacOS"
    printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.understudy.app</string></dict></plist>\n' > "$UA/Understudy.app/Contents/Info.plist"
    : > "$U/tcc.log"
    (
        set -euo pipefail
        export PATH="$U/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" HOME="$UH" UNDERSTUDY_APPS="$UA" UNDERSTUDY_HOME="$UD"
        source "$MAC/scripts/common.sh"
        source "$MAC/scripts/models.sh"
        source "$MAC/scripts/agents.sh"
        source "$MAC/scripts/uninstall.sh"
        read_settings
        APP="$UA/Understudy.app"; COMMAND="$UH/.local/bin/understudy"; IS_TEST=""
        id_of() { plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null || true; }
        line() { printf '%-8s %-18s %s\n' "$1" "$2" "$3"; }
        uninstall --everything > "$U/u7b.out"
    ) || fail "7b: uninstall with Voice.app failed"
    grep -q 'reset All dev.understudy.voice' "$U/tcc.log" || fail "7b: voice TCC not reset when Voice.app present"
    [[ ! -e "$UH/Library/Application Support/Talk Back/Transcripts/t.txt" ]] || fail "7b: Talk Back transcripts not removed when Voice.app present"

    # Signing keychain missing or unlock failure stops before codesign.
    mkdir -p "$UD/Signing" "$U/signbin"
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 1 -subj "/CN=Test" -keyout "$U/k.pem" -out "$UD/Signing/certificate.pem" >/dev/null 2>&1
    if (
        set -euo pipefail
        export UNDERSTUDY_HOME="$UD"
        source "$MAC/scripts/common.sh"
        read_settings; SIGN_IDENTITY=self
        choose_identity
    ) > "$U/s9a.out" 2>&1; then fail "9a: choose_identity did not stop with missing keychain"; fi
    grep -q 'Move .*Signing away' "$U/s9a.out" || fail "9a: recovery message missing"

    : > "$UD/Signing/signing.keychain-db"; echo "pw" > "$UD/Signing/password"
    cat > "$U/signbin/security" <<'EOF'
#!/bin/sh
echo "security: SecKeychainUnlock: The user name or passphrase you entered is not correct." >&2
exit 0
EOF
    cat > "$U/signbin/codesign" <<EOF
#!/bin/sh
echo "CALLED" > "$U/codesign-called"
exit 0
EOF
    chmod +x "$U/signbin/"*
    if (
        set -euo pipefail
        export PATH="$U/signbin:/usr/bin:/bin:/usr/sbin:/sbin" UNDERSTUDY_HOME="$UD"
        source "$MAC/scripts/common.sh"
        SIGN_KIND=self; SIGN_AS=dummy
        sign "$U/dummy"
    ) > "$U/s9b.out" 2>&1; then fail "9b: sign did not stop on unlock stderr"; fi
    [[ ! -e "$U/codesign-called" ]] || fail "9b: codesign ran after failed unlock"
    grep -q 'Move .*Signing away' "$U/s9b.out" || fail "9b: recovery message missing on unlock failure"

    # models.sh fetch retries once from start on curl 33 (range rejected) and on corrupt .part.
    mkdir -p "$U/curlbin" "$U/dl"
    local good="good model content" goodsum
    goodsum="$(printf '%s' "$good" | shasum -a 256 | cut -d' ' -f1)"
    cat > "$U/curlbin/curl" <<EOF
#!/bin/sh
cont=0; out=""
while [ \$# -gt 0 ]; do
    case "\$1" in
    -C) cont=1; shift 2;;
    -o) out="\$2"; shift 2;;
    *) shift;;
    esac
done
if [ "\$CURL_MODE" = "33" ] && [ "\$cont" = 1 ]; then exit 33; fi
if [ "\$CURL_MODE" = "corrupt" ] && [ "\$cont" = 1 ]; then printf 'bad' >> "\$out"; exit 0; fi
printf '%s' "$good" > "\$out"
EOF
    chmod +x "$U/curlbin/curl"
    printf 'stale' > "$U/dl/a.bin.part"
    (
        set -euo pipefail
        export PATH="$U/curlbin:/usr/bin:/bin:/usr/sbin:/sbin" CURL_MODE=33
        source "$MAC/scripts/common.sh"
        source "$MAC/scripts/models.sh"
        fetch "test model" "https://example.com/a" "$goodsum" "$U/dl/a.bin" >/dev/null
    ) || fail "10a: fetch did not recover from curl 33"
    [[ "$(cat "$U/dl/a.bin")" == "$good" ]] || fail "10a: wrong file content"

    printf 'corrupt' > "$U/dl/b.bin.part"
    (
        set -euo pipefail
        export PATH="$U/curlbin:/usr/bin:/bin:/usr/sbin:/sbin" CURL_MODE=corrupt
        source "$MAC/scripts/common.sh"
        source "$MAC/scripts/models.sh"
        fetch "test model" "https://example.com/b" "$goodsum" "$U/dl/b.bin" >/dev/null
    ) || fail "10b: fetch did not recover from corrupt .part"
    [[ "$(cat "$U/dl/b.bin")" == "$good" ]] || fail "10b: wrong file content after corrupt .part"

    # build-engine.sh uses -Xlinker -force_load -Xlinker so a comma in the path works.
    grep -q -- '-Xlinker -force_load -Xlinker "\$archive"' "$MAC/voice/scripts/build-engine.sh" || fail "11: build-engine.sh missing -Xlinker"
    mkdir -p "$U/a,b"
    printf 'int understudy_comma_test(void) { return 1; }\n' > "$U/a,b/t.c"
    clang -c -arch arm64 "$U/a,b/t.c" -o "$U/a,b/t.o"
    ar rcs "$U/a,b/libt.a" "$U/a,b/t.o"
    clang++ -r -arch arm64 -nostdlib -Xlinker -force_load -Xlinker "$U/a,b/libt.a" -o "$U/a,b/out.o" || fail "11: -Xlinker -force_load failed with comma in path"

    # CDPATH does not break script directory resolution.
    mkdir -p "$U/cdpath/mac" "$U/cdpath/scripts"
    (
        set -euo pipefail
        export CDPATH="$U/cdpath"
        "$MAC/setup.sh" help >/dev/null
        out="$(source "$MAC/scripts/common.sh"; printf '%s' "$MAC")"
        [[ "$out" == "$MAC" ]]
    ) || fail "12: CDPATH broke script folder resolution"

    echo "All setup unit tests passed."
}

unit_tests
[[ "${1:-}" != --unit ]] || exit 0

mkdir -p "$H/.cursor" "$H/.codex" "$H/.gemini/config" "$H/Library/Application Support/Code/User" "$H/.config/opencode"
printf 'model = "x"\n\n[mcp_servers.other]\ncommand = "y"\n' > "$H/.codex/config.toml"
printf '{\n\t// mine\n\t"servers": {\n\t\t"other": { "url": "https://example.com//x" } // keep\n\t}\n}\n' > "$H/Library/Application Support/Code/User/mcp.json"
printf '{ "theme": "x", "mcp": { "other": { "type": "remote", "url": "https://example.com" } } }\n' > "$H/.config/opencode/opencode.json"
cp -R "$H" "$T/before"

setup check $NO_VOICE | tee "$T/out"; has '^later +Understudy +not yet'
diff -r "$T/before" "$H" || fail "check changed something"
setup $NO_VOICE
APP="$T/apps/Understudy.app"
codesign --verify --strict --deep "$APP" || fail "the signature isn't right"
[[ -n "$NO_VOICE" || -d "$APP/Contents/Helpers/Voice.app" ]] || fail "the voice isn't in it"

( ENDS=1; run "$APP/Contents/MacOS/understudy" serve ) > "$T/serve.log" 2>&1 & SERVER=$!
for i in $(seq 100); do [[ -S "$T/data/understudy.sock" ]] && break; sleep 0.1; done
answer="$(printf '{"command":"ping","args":{},"who":""}\n' | nc -w 3 -U "$T/data/understudy.sock" | head -1)"
[[ "$answer" == '{"result":{'* ]] || fail "it doesn't answer: $answer $(cat "$T/serve.log")"
echo "It answers: $answer"

setup agents | tee "$T/out"; for a in Codex Antigravity Cursor "VS Code" OpenCode; do has "^ok +$a +connected"; done
setup agents | tee "$T/out"; has '^ok +Cursor +was connected already'
printf '%s\n%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' |
    run "$(osascript -l JavaScript "$MAC/scripts/entry.js" get "$H/.cursor/mcp.json" mcpServers understudy)" mcp > "$T/out" || true
grep -q queue_task "$T/out" || fail "what was written for Cursor doesn't start"
setup check $NO_VOICE | tee "$T/out"; has '^ok +Understudy'; has '^ok +Command'; has '^ok +Running'; has '^ok +Agents +.*Codex'

# As an update: it ends the one that runs, and the next build has the same signature.
codesign -d -r- "$APP" 2>/dev/null > "$T/first"
[[ -z "${TWICE:-}" ]] || { setup $NO_VOICE; codesign --verify -R="$(sed 's/^designated => //' "$T/first")" "$APP" || fail "macOS would take the update for another app"; }

setup uninstall --everything </dev/null
wait "$SERVER" 2>/dev/null || true; SERVER=""
[[ ! -e "$T/apps/Understudy.app" && ! -e "$T/data" ]] || fail "left: $(ls -A "$T/apps" "$T/data" 2>/dev/null)"
[[ ! -e "$MAC/models" && ! -e "$MAC/app/.build" && ! -e "$MAC/app/Sources/AgentCore/IdsLocal.swift" ]] || fail "what was built is still there"
[[ -z "$(find "$H" -name '*understudy*')" ]] || fail "left: $(find "$H" -name '*understudy*')"
(CDPATH= cd "$T/before" && find . -type f) | while IFS= read -r f; do cmp "$T/before/$f" "$H/$f" || fail "a settings file isn't as it was"; done
echo "The settings files are as they were."
echo; echo "All of it works."
