# Read by setup.sh: puts Understudy into the settings of the agents on this Mac, and takes it out again. Agents that aren't here are left out.
# Each agent's own command does it where there is one. Otherwise one entry is written into its settings file, a copy of which is kept beside it.
# An entry that is there already stays, unless the program it names is gone.
PROGRAM="$APPS/Understudy.app/Contents/MacOS/understudy"
SKILLS="$(dirname "$MAC")/skills"
TILDE="~"
AGENTS="claude codex gemini antigravity cursor vscode windsurf devin opencode"

name_of() {
    case "$1" in claude) echo "Claude Code";; codex) echo Codex;; gemini) echo "Gemini CLI";; antigravity) echo Antigravity;; cursor) echo Cursor;; vscode) echo "VS Code";;
    windsurf) echo Windsurf;; devin) echo "Devin Desktop";; opencode) echo OpenCode;; esac
}
tool() { # its command, also when this shell's PATH doesn't have it
    local d; command -v "$1" 2>/dev/null && return
    for d in "$HOME/.local/bin" /opt/homebrew/bin /usr/local/bin; do [[ -x "$d/$1" ]] && { echo "$d/$1"; return; }; done
    return 1
}
is_here() {
    case "$1" in
    claude) tool claude >/dev/null || [[ -d "$HOME/.claude" ]];;
    codex) tool codex >/dev/null || [[ -d "$HOME/.codex" ]];;
    gemini) tool gemini >/dev/null;;
    antigravity) tool agy >/dev/null || [[ -d "$HOME/.gemini/config" ]];;
    cursor) [[ -d "$HOME/.cursor" ]];;
    vscode) [[ -d "$HOME/Library/Application Support/Code/User" ]];;
    windsurf) [[ -d "$HOME/.codeium/windsurf" ]];;
    devin) [[ -d "$HOME/.config/devin" ]];;
    opencode) tool opencode >/dev/null || [[ -d "$HOME/.config/opencode" ]];;
    esac
}
# FILE: its settings. KEYS: where in them the entry stands. ENTRY: what it looks like.
place() {
    ENTRY="{\"command\": \"$PROGRAM\", \"args\": [\"mcp\"]}"; KEYS=(mcpServers understudy)
    case "$1" in
    claude) FILE="$HOME/.claude.json";;
    codex) FILE="$HOME/.codex/config.toml";;
    gemini) FILE="$HOME/.gemini/settings.json";;
    antigravity) FILE="$HOME/.gemini/config/mcp_config.json";;
    cursor) FILE="$HOME/.cursor/mcp.json";;
    vscode) FILE="$HOME/Library/Application Support/Code/User/mcp.json"; KEYS=(servers understudy); ENTRY="{\"type\": \"stdio\", \"command\": \"$PROGRAM\", \"args\": [\"mcp\"]}";;
    windsurf) FILE="$HOME/.codeium/windsurf/mcp_config.json";;
    devin) FILE="$HOME/.config/devin/mcp_config.json";;
    opencode)
        FILE="$HOME/.config/opencode/opencode.json"; [[ ! -f "${FILE}c" && ! -L "${FILE}c" ]] || FILE="${FILE}c"
        KEYS=(mcp understudy); ! new_opencode || KEYS=(mcp servers understudy)
        ENTRY="{\"type\": \"local\", \"command\": [\"$PROGRAM\", \"mcp\"], \"enabled\": true}";;
    esac
}
new_opencode() { # its second version keeps the entries one step deeper
    local o v; o="$(tool opencode)" || { [[ -f "$FILE" && "$(json has "$FILE" mcp servers 2>/dev/null)" == 1 ]]; return; }
    v="$(quick "$o" --version 2>/dev/null | grep -oE '[0-9]+\.' | head -1)"; [[ "${v%.}" -ge 2 ]] 2>/dev/null
}
quick() { perl -e 'alarm 60; exec @ARGV or exit 127' "$@" </dev/null; } # no agent's command may wait for ever
json() { osascript -l JavaScript "$MAC/scripts/entry.js" "$@"; }
real_path() { perl -MCwd=abs_path -e 'print abs_path($ARGV[0])' "$1"; }
codex_plain() { # without codex, write only if every mention of mcp_servers outside comments is a [mcp_servers.name…] header
    awk '{
        sub(/\r$/, ""); s = ""; dq = 0; sq = 0
        for (i = 1; i <= length($0); i++) {
            c = substr($0, i, 1)
            if (dq) { if (c == "\\" && i < length($0)) { s = s c substr($0, ++i, 1); continue }; if (c == "\"") dq = 0 }
            else if (sq) { if (c == "'"'"'") sq = 0 }
            else { if (c == "#") break; if (c == "\"") dq = 1; else if (c == "'"'"'") sq = 1 }
            s = s c
        }
        if (s ~ /mcp_servers/ && s !~ /^[ \t]*\[mcp_servers\.[^]]+\][ \t]*$/) exit 1
    }' "$1"
}

now() { # the program that its entry starts, or nothing
    [[ -f "$FILE" ]] || return 0
    if [[ "$1" == codex ]]; then
        awk '{ sub(/\r$/, "") }
             /^[ \t]*\[/ { on = ($0 ~ /^[ \t]*\[mcp_servers\.(understudy|"understudy"|'"'"'understudy'"'"')\][ \t]*(#.*)?$/); if (on) found = 1 }
             on && /^[ \t]*command[ \t]*=/ {
                 v = $0; sub(/^[^=]*=[ \t]*/, "", v); q = substr(v, 1, 1)
                 if (q == "\"" || q == "'"'"'") {
                     out = ""
                     for (i = 2; i <= length(v); i++) {
                         c = substr(v, i, 1)
                         if (q == "\"" && c == "\\" && i < length(v)) { out = out substr(v, ++i, 1); continue }
                         if (c == q) break
                         out = out c
                     }
                     print out
                 } else { sub(/[ \t]*(#.*)?$/, "", v); print v }
                 done = 1; exit
             }
             END { if (found && !done) print "(something else)" }' "$FILE"
    else json get "$FILE" "${KEYS[@]}"; fi
}
works() { [[ "$1" != /* && -n "$1" ]] || [[ -x "$1" ]]; } # a name without a path is somebody's own way, and stays

keep_copy() {
    [[ -f "$FILE" ]] || return 0
    BACKUP="$FILE.before-understudy"; [[ ! -e "$BACKUP" ]] || BACKUP="$BACKUP-$(date +%Y%m%d-%H%M%S)"
    cp -p "$FILE" "$BACKUP"
}
has_backup() { local b; for b in "$FILE.before-understudy"*; do [[ -e "$b" || -L "$b" ]] && return 0; done; return 1; }
drop_tmp() { chmod -N "$1" 2>/dev/null || true; rm -f "$1"; }
# Writes beside the real file (following a link) with the same rights, xattrs and ACLs, checks nothing changed since it was read, then replaces it in one step.
rewrite() { # new text, put or remove, snapshot before (empty if new), allow empty (1 for codex remove)
    local new="$1" mode="$2" before="$3" allow_empty="${4:-0}" target tmp
    [[ $allow_empty == 1 || -s "$new" ]] || return 1
    if [[ -L "$FILE" && ! -e "$FILE" ]]; then echo "$FILE is a link that leads nowhere"; return 1; fi
    if [[ -n "$before" ]]; then
        [[ -f "$FILE" ]] || { echo "$FILE changed while it was being edited"; return 1; }
        target="$(real_path "$FILE")" || return 1
        [[ -w "$target" ]] || { echo "$FILE is read-only, so it was left alone"; return 1; }
        ! cmp -s "$new" "$before" || return 0
        [[ "$mode" != put || -n "$BACKUP" ]] || keep_copy || return 1
        tmp="$(mktemp "$(dirname "$target")/.understudy.XXXXXX")" || return 1
        if ! cp -p "$target" "$tmp" || ! cat "$new" > "$tmp"; then drop_tmp "$tmp"; return 1; fi
        if [[ ! -f "$FILE" || "$(real_path "$FILE" 2>/dev/null)" != "$target" ]] || ! cmp -s "$before" "$target"; then
            drop_tmp "$tmp"; echo "$FILE changed while it was being edited"; return 1
        fi
        mv -f "$tmp" "$target" || { drop_tmp "$tmp"; return 1; }
    else
        [[ ! -e "$FILE" && ! -L "$FILE" ]] || { echo "$FILE changed while it was being edited"; return 1; }
        mkdir -p "$(dirname "$FILE")"
        tmp="$(mktemp "$(dirname "$FILE")/.understudy.XXXXXX")" || return 1
        if ! cat "$new" > "$tmp"; then drop_tmp "$tmp"; return 1; fi
        if [[ -e "$FILE" || -L "$FILE" ]]; then drop_tmp "$tmp"; echo "$FILE changed while it was being edited"; return 1; fi
        mv -f "$tmp" "$FILE" || { drop_tmp "$tmp"; return 1; }
    fi
}
edit() { # put or remove. Codex's file is TOML: there a table of its own stands at the end
    local new before="" ok=0 eol=$'\n' allow=0
    if [[ -L "$FILE" && ! -e "$FILE" ]]; then echo "$FILE is a link that leads nowhere"; return 1; fi
    if [[ -f "$FILE" && ! -w "$FILE" ]]; then echo "$FILE is read-only, so it was left alone"; return 1; fi
    new="$(mktemp)"
    if [[ -f "$FILE" ]]; then before="$(mktemp)"; cp "$FILE" "$before" || { rm -f "$new" "$before"; return 1; }; fi
    if [[ "$1 $2" == "put codex" ]]; then
        if [[ -n "$before" ]] && ! codex_plain "$before"; then echo "$FILE writes mcp_servers in another form"; ok=1
        else
            if [[ -n "$before" ]]; then
                ! grep -q $'\r' "$before" || eol=$'\r\n'
                cat "$before" > "$new"
                if [[ -s "$before" ]]; then
                    [[ -z "$(tail -c 1 "$before")" ]] || printf '%s' "$eol" >> "$new"
                    printf '%s' "$eol" >> "$new"
                fi
            fi
            printf '[mcp_servers.understudy]%scommand = "%s"%sargs = ["mcp"]%s' "$eol" "$PROGRAM" "$eol" "$eol" >> "$new"
        fi
    elif [[ "$2" == codex ]]; then
        if [[ -z "$before" ]]; then :
        elif ! codex_plain "$before"; then echo "$FILE writes mcp_servers in another form"; ok=1
        else
            awk '{
                s = $0; sub(/\r$/, "", s)
                if (depth == 0 && s ~ /^[ \t]*\[/) {
                    was = skip
                    skip = (s ~ /^[ \t]*\[mcp_servers\.(understudy|"understudy"|'"'"'understudy'"'"')(\]|\.)/)
                    if (skip && !was) { sub(/[^\n]*\n$/, "", empty); trail = "" }
                    else if (skip && was) { if (trail ~ /^[ \t\r\n]*$/) trail = "" }
                    else if (!skip && was) {
                        if (empty != "") { printf "%s", empty; empty = "" }
                        if (!printed) sub(/^([ \t]*\r?\n)+/, "", trail)
                        if (trail != "") { printf "%s", trail; printed = 1; trail = "" }
                    }
                    if (skip) next
                }
                if (skip) {
                    if (depth == 0 && s ~ /^[ \t]*(#.*)?$/) { trail = trail $0 "\n"; next }
                    trail = ""
                    if (s ~ /"""|'"'"''"'"''"'"'/) exit 1 # a long text: where it ends is not looked for
                    dq = 0; sq = 0
                    for (i = 1; i <= length(s); i++) {
                        c = substr(s, i, 1)
                        if (dq) { if (c == "\\" && i < length(s)) { i++; continue }; if (c == "\"") dq = 0 }
                        else if (sq) { if (c == "'"'"'") sq = 0 }
                        else {
                            if (c == "#") break
                            if (c == "\"") dq = 1
                            else if (c == "'"'"'") sq = 1
                            else if (c == "[") depth++
                            else if (c == "]" && depth > 0) depth--
                        }
                    }
                    next
                }
                if (s ~ /^[ \t]*$/) { empty = empty $0 "\n"; next }
                printf "%s", empty; empty = ""; print; printed = 1
            }
            END {
                printf "%s", empty
                if (skip && trail ~ /[^ \t\r\n]/) {
                    if (!printed) sub(/^([ \t]*\r?\n)+/, "", trail)
                    printf "%s", trail
                }
            }' "$before" > "$new" || { echo "$FILE has a long text in this entry, so it was left alone"; ok=1; }
        fi
    elif [[ "$1" == put ]]; then json put "${before:-$FILE}" "${KEYS[@]}" "$ENTRY" > "$new" || ok=1
    else json remove "${before:-$FILE}" "${KEYS[@]}" > "$new" || ok=1; fi
    if [[ $ok == 0 && "$1" == remove && ! -L "$FILE" ]] && ! has_backup && [[ "$(tr -d ' \t\r\n' < "$new")" =~ ^(\{(\"[a-zA-Z]+\":\{(\"servers\":\{\})?\})?\})?$ ]]; then
        # Nothing but our entry was in it, and there was no file before: then there is none again.
        if [[ -n "$before" ]]; then
            if [[ -f "$FILE" && -w "$FILE" ]] && cmp -s "$before" "$FILE"; then rm -f "$FILE"; else echo "$FILE changed while it was being edited"; ok=1; fi
        fi
    elif [[ $ok == 0 ]]; then
        [[ "$1 $2" != "remove codex" ]] || allow=1
        rewrite "$new" "$1" "$before" "$allow" || ok=1
    fi
    rm -f "$new" "$before"; return $ok
}
put() {
    local t
    case "$1" in
    claude) t="$(tool claude)" || { echo "its command isn't there"; return 1; }; quick "$t" mcp add --scope user understudy -- "$PROGRAM" mcp;;
    codex) if t="$(tool codex)"; then quick "$t" mcp add understudy -- "$PROGRAM" mcp; else edit put codex; fi;;
    gemini) quick "$(tool gemini)" mcp add -s user understudy "$PROGRAM" mcp;;
    antigravity) if t="$(tool agy)"; then quick "$t" mcp add understudy -- "$PROGRAM" mcp; else edit put "$1"; fi;;
    *) edit put "$1";;
    esac
}
take_out() {
    local t
    case "$1" in
    claude) t="$(tool claude)" || { echo "its command isn't there"; return 1; }; quick "$t" mcp remove --scope user understudy;;
    codex) if t="$(tool codex)"; then quick "$t" mcp remove understudy; else edit remove codex; fi;;
    gemini) quick "$(tool gemini)" mcp remove -s user understudy;;
    antigravity) if t="$(tool agy)"; then quick "$t" mcp remove understudy; else edit remove "$1"; fi;;
    *) edit remove "$1";;
    esac
}
by_hand() { echo "Add it yourself: the command is \"$PROGRAM\" with the one argument \"mcp\", in ${FILE/#$HOME/$TILDE}"; }
by_hand_codex() {
    printf 'Add it to %s yourself:\n  [mcp_servers.understudy]\n  command = "%s"\n  args = ["mcp"]\n  (or inside mcp_servers: understudy = { command = "%s", args = ["mcp"] })' "${FILE/#$HOME/$TILDE}" "$PROGRAM" "$PROGRAM"
}

skills_folder() { case "$1" in claude) echo "$HOME/.claude/skills";; codex) echo "$HOME/.agents/skills";; *) return 1;; esac; }
is_our_link() { [[ -L "$1" && "$(readlink "$1")" == */skills/"$(basename "$1")" ]]; }
link_skills() {
    local to parent s; to="$(skills_folder "$1")" || return 0
    parent="$(dirname "$to")"
    if [[ -L "$parent" && ! -e "$parent" ]]; then echo "  skipped skills: ${parent/#$HOME/$TILDE} is a link that leads nowhere"; return 0; fi
    if [[ -L "$to" && ! -e "$to" ]]; then echo "  skipped skills: ${to/#$HOME/$TILDE} is a link that leads nowhere"; return 0; fi
    if ! mkdir -p "$to" 2>/dev/null; then echo "  skipped skills: could not create ${to/#$HOME/$TILDE}"; return 0; fi
    for s in understudy understudy-setup; do
        if is_our_link "$to/$s" && [[ ! -e "$to/$s" ]]; then rm -f "${to:?}/${s:?}" 2>/dev/null || true; fi # what it pointed to has gone
        if [[ -e "$to/$s" || -L "$to/$s" ]]; then continue; fi
        ln -s "$SKILLS/$s" "$to/$s" 2>/dev/null || { echo "  skipped skill $s: could not link into ${to/#$HOME/$TILDE}"; return 0; }
    done
}
unlink_skills() { # only links, and only ours
    local to s; to="$(skills_folder "$1")" || return 0
    for s in understudy understudy-setup; do
        if is_our_link "$to/$s" && [[ ! -e "$to/$s" || "$(readlink "$to/$s")" == "$SKILLS/$s" ]]; then rm -f "${to:?}/${s:?}" 2>/dev/null || true; rmdir "$to" 2>/dev/null && rmdir "$(dirname "$to")" 2>/dev/null || true; fi
    done
}

connect_agents() {
    local a c out any="" none=""
    [[ -x "$PROGRAM" ]] || stop "Understudy isn't installed yet. Run mac/setup.sh first."
    for a in $AGENTS; do
        if ! is_here "$a"; then none="$none, $(name_of "$a")"; continue; fi
        any=1; place "$a"; BACKUP=""
        if [[ -L "$FILE" && ! -e "$FILE" ]]; then line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} is a link that leads nowhere, so it was left alone. $(by_hand)"; continue; fi
        c="$(now "$a" 2>/dev/null)" || { line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} can't be read, so it was left alone. $(by_hand)"; continue; }
        if [[ -n "$c" ]] && works "$c"; then link_skills "$a"; line ok "$(name_of "$a")" "was connected already"; continue; fi
        if [[ -f "$FILE" && ! -w "$FILE" ]]; then line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} is read-only, so it was left alone. $(by_hand)"; continue; fi
        if [[ "$a" == claude ]] && ! tool claude >/dev/null; then
            line missing "$(name_of "$a")" "its command isn't there. $(by_hand)"; continue
        fi
        if [[ "$a" == codex ]] && ! tool codex >/dev/null && [[ -f "$FILE" ]] && ! codex_plain "$FILE"; then
            line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} writes mcp_servers in another form, so it was left alone."
            by_hand_codex; echo; continue
        fi
        keep_copy || { line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} can't be copied, so it was left alone. $(by_hand)"; continue; }
        [[ -z "$c" ]] || take_out "$a" >/dev/null 2>&1 || true
        out="$(mktemp)"; put "$a" > "$out" 2>&1 || true
        if [[ "$(now "$a" 2>/dev/null)" == "$PROGRAM" ]]; then
            link_skills "$a"; line ok "$(name_of "$a")" "connected$([[ -z "$c" ]] || echo ", instead of $c, which is gone")$([[ -z "$BACKUP" ]] || echo ". The settings from before: ${BACKUP/#$HOME/$TILDE}")"
        else
            if [[ -n "$BACKUP" && -f "$FILE" ]] && cmp -s "$BACKUP" "$FILE"; then rm -f "$BACKUP"; BACKUP=""; fi
            line missing "$(name_of "$a")" "that didn't work: $(tail -1 "$out" | cut -c1-200)$([[ -z "$BACKUP" ]] || echo ". The settings from before: ${BACKUP/#$HOME/$TILDE}"). $(by_hand)"
        fi
        rm -f "$out"
    done
    [[ -z "$none" ]] || echo "Not on this Mac: ${none#, }."
    [[ -z "$any" ]] || echo "Agents that are open now see it after a restart."
}
remove_agents() {
    local a c out b kept
    for a in $AGENTS; do
        is_here "$a" || continue
        place "$a"; BACKUP=""; unlink_skills "$a"
        if [[ -L "$FILE" && ! -e "$FILE" ]]; then line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} is a link that leads nowhere, so it was left alone"; continue; fi
        c="$(now "$a" 2>/dev/null)" || { line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} can't be read, so it was left alone"; continue; }
        if [[ -z "$c" ]]; then continue; fi
        # One that somebody set up differently is theirs.
        if [[ "$c" != "$PROGRAM" ]] && works "$c"; then line ok "$(name_of "$a")" "its entry starts something else ($c), so it stays"; continue; fi
        if [[ -f "$FILE" && ! -w "$FILE" ]]; then line missing "$(name_of "$a")" "${FILE/#$HOME/$TILDE} is read-only, so it was left alone"; continue; fi
        out="$(mktemp)"; take_out "$a" > "$out" 2>&1 || true
        if [[ -z "$(now "$a" 2>/dev/null)" ]]; then
            kept=""
            for b in "$FILE.before-understudy"*; do
                [[ -e "$b" || -L "$b" ]] || continue
                if [[ -f "$FILE" && -f "$b" ]] && cmp -s "$b" "$FILE"; then rm -f "$b"
                else kept="$kept, ${b/#$HOME/$TILDE}"; fi
            done
            line ok "$(name_of "$a")" "taken out$([[ -z "$kept" ]] || echo ". Kept copy that differs: ${kept#, }")"
        else line missing "$(name_of "$a")" "that didn't work: $(tail -1 "$out" | cut -c1-200). Take \"understudy\" out of $FILE yourself"; fi
        rm -f "$out"
    done
}
check_agents() {
    local a c with="" without=""
    for a in $AGENTS; do
        is_here "$a" || continue
        place "$a"; c="$(now "$a" 2>/dev/null || true)"
        if [[ -n "$c" ]] && works "$c"; then with="$with, $(name_of "$a")"; else without="$without, $(name_of "$a")"; fi
    done
    [[ -z "$with" ]] || line ok Agents "${with#, }"
    [[ -z "$without" ]] || line later Agents "not connected: ${without#, }. Run: mac/setup.sh agents"
}
