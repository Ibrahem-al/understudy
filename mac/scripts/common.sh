# Read by setup.sh and by both build.sh. It takes the settings from mac/local.env, chooses what to sign with, and writes the ids into the code.
# Plain bash 3.2, as macOS has it.
#
# mac/local.env isn't in the repo and doesn't have to exist. One NAME=value per line; it is read as text and never run:
#   APP_ID=, VOICE_ID=              by what macOS knows the two programs. Changing them later loses their permissions
#   KEY_ITEM=, VOICE_KEY_ITEM=      the Keychain items with the Anthropic API key
#   SIGN_IDENTITY=                  empty: chosen for you. A name or SHA-1 from `security find-identity -v -p codesigning`. self: a certificate made on this Mac. -: none
#   MODELS_FOLDER=                  one more folder where the speech model may already lie
#   BETTER_HEARING=                 no: without the second speech model (2.35 GB), which hears names better
MAC="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APPS="${UNDERSTUDY_APPS:-/Applications}"                                       # for tests: where the app goes,
DATA="${UNDERSTUDY_HOME:-$HOME/Library/Application Support/Understudy}"        # and where its data lies
CERTIFICATE_NAME="Understudy (made on this Mac)"
SIGNING="$DATA/Signing"

stop() { echo "Stopped: $*" >&2; exit 1; }

setting() { # name, what it is without one, what it may look like
    local v="" text='^('"$3"')$'
    [[ ! -f "$MAC/local.env" ]] || v="$(sed -n "s/^[[:space:]]*$1=//p" "$MAC/local.env" | tail -1 | sed -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/')"
    v="${v:-$2}"
    [[ "$v" =~ $text ]] || stop "$1 in mac/local.env can't be \"$v\"."
    printf '%s' "$v"
}
read_settings() {
    local id='[A-Za-z0-9][A-Za-z0-9.-]{2,99}' item='[A-Za-z0-9][A-Za-z0-9._-]{2,99}'
    APP_ID="$(setting APP_ID dev.understudy.app "$id")" || exit 1
    VOICE_ID="$(setting VOICE_ID dev.understudy.voice "$id")" || exit 1
    KEY_ITEM="$(setting KEY_ITEM understudy-anthropic "$item")" || exit 1
    VOICE_KEY_ITEM="$(setting VOICE_KEY_ITEM "$VOICE_ID" "$item")" || exit 1
    SIGN_IDENTITY="$(setting SIGN_IDENTITY "" '[^"\]{0,200}')" || exit 1
    MODELS_FOLDER="$(setting MODELS_FOLDER "" '([~/][^"\]*)?')" || exit 1
    MODELS_FOLDER="${MODELS_FOLDER/#\~\//$HOME/}"
    BETTER_HEARING="${BETTER_HEARING:-$(setting BETTER_HEARING yes "yes|no")}" || exit 1
    [[ "$APP_ID" != "$VOICE_ID" ]] || stop "APP_ID and VOICE_ID in mac/local.env have to differ."
}

signing_password() {
    local pw=""
    [[ -f "$SIGNING/password" ]] && pw="$(tr -d '\r\n' < "$SIGNING/password" 2>/dev/null)" || true
    [[ -n "${pw//[[:space:]]/}" ]] && printf '%s' "$pw" || true
}

# What to sign with. SIGN_KIND: apple, other, self or none. SIGN_AS: what codesign gets. SIGN_PIN: the certificate the two programs have to share, when it isn't one of Apple's. SIGN_WORDS: for people.
# A certificate that was made here once is used from then on, so that a new one from Apple doesn't cost all the permissions. SIGN_IDENTITY changes that.
choose_identity() { # look: only says what it would be
    local found; SIGN_PIN=""; found="$(security find-identity -v -p codesigning 2>/dev/null | grep -E '^ +[0-9]+\) [0-9A-F]{40} "')" || true
    case "$SIGN_IDENTITY" in
    -) SIGN_KIND=none; SIGN_AS=-; SIGN_WORDS="nothing (SIGN_IDENTITY=-)"; return;;
    self) found="";;
    "") if [[ -f "$SIGNING/certificate.pem" ]]; then found=""; else found="$(grep -E '"(Apple Development|Developer ID Application)' <<<"$found" | head -1)" || true; fi;;
    *) found="$(grep -F -- "$SIGN_IDENTITY" <<<"$found" | head -1)" || true; [[ -n "$found" ]] || stop "there is no valid certificate \"$SIGN_IDENTITY\" on this Mac. See: security find-identity -v -p codesigning";;
    esac
    if [[ -n "$found" ]]; then
        SIGN_KIND=apple; SIGN_AS="$(awk '{print $2}' <<<"$found")"; SIGN_WORDS="your certificate from Apple"
        grep -qE '"(Apple|Developer ID|Mac Developer|3rd Party Mac)' <<<"$found" || { SIGN_KIND=other; SIGN_PIN="$SIGN_AS"; SIGN_WORDS="your own certificate"; }
        return
    fi
    SIGN_KIND=self; SIGN_WORDS="a certificate made on this Mac"; SIGN_AS=""
    if [[ -f "$SIGNING/certificate.pem" ]]; then
        [[ "${1:-}" == look || ( -f "$SIGNING/signing.keychain-db" && -n "$(signing_password)" ) ]] ||
            stop "the signing keychain in $SIGNING is missing or damaged. Move $SIGNING away and run mac/setup.sh again; macOS will ask for permissions once more."
    elif [[ "${1:-}" != look ]]; then
        make_certificate
    fi
    [[ ! -f "$SIGNING/certificate.pem" ]] || SIGN_AS="$(/usr/bin/openssl x509 -in "$SIGNING/certificate.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
    SIGN_PIN="$SIGN_AS"
}

# For everybody without an Apple developer account. It lies in a keychain file of its own with a random password, is trusted for nothing, and is only good for signing code:
# macOS then knows the app again after an update. The two programs only accept each other with this very certificate.
# Any program that runs as you could use it, as it could with a developer's certificate from Apple.
make_certificate() {
    local work password; work="$(mktemp -d)"; password="$(/usr/bin/openssl rand -hex 24)"
    mkdir -p "$SIGNING"; chmod 700 "$SIGNING"
    (
        umask 077
        printf '[req]\ndistinguished_name=n\nx509_extensions=e\nprompt=no\n[n]\nCN=%s\n[e]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' "$CERTIFICATE_NAME" > "$work/request"
        /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config "$work/request" -keyout "$work/key" -out "$work/certificate" &&
            /usr/bin/openssl pkcs12 -export -inkey "$work/key" -in "$work/certificate" -name "$CERTIFICATE_NAME" -passout pass:once -out "$work/both.p12" &&
            printf '%s' "$password" > "$SIGNING/password"
    ) 2> "$work/log" || { cat "$work/log" >&2; rm -rf "$work"; stop "the certificate could not be made."; }
    rm -f "$SIGNING/signing.keychain-db"
    # Through its standard input: a password among a program's arguments can be read by others.
    security -i > "$work/log" 2>&1 <<COMMANDS || true
create-keychain -p "$password" "$SIGNING/signing.keychain-db"
set-keychain-settings "$SIGNING/signing.keychain-db"
unlock-keychain -p "$password" "$SIGNING/signing.keychain-db"
import "$work/both.p12" -k "$SIGNING/signing.keychain-db" -f pkcs12 -P once -T /usr/bin/codesign
set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$SIGNING/signing.keychain-db"
COMMANDS
    if ! security find-identity -p codesigning "$SIGNING/signing.keychain-db" 2>/dev/null | grep -qF "$CERTIFICATE_NAME"; then
        cat "$work/log" >&2; rm -rf "$work" "$SIGNING"; stop "the certificate could not be put into its keychain."
    fi
    mv "$work/certificate" "$SIGNING/certificate.pem"; rm -rf "$work"
    security lock-keychain "$SIGNING/signing.keychain-db"
}

sign() { # everything for codesign except what to sign with
    [[ "$SIGN_KIND" == self ]] || { codesign --force --options runtime --sign "$SIGN_AS" "$@"; return; }
    local pw err ok=0
    pw="$(signing_password)"
    [[ -f "$SIGNING/signing.keychain-db" && -n "$pw" ]] ||
        stop "the signing keychain in $SIGNING is missing or damaged. Move $SIGNING away and run mac/setup.sh again; macOS will ask for permissions once more."
    pw="${pw//\\/\\\\}"; pw="${pw//\"/\\\"}"
    err="$(security -i 2>&1 >/dev/null <<< "unlock-keychain -p \"$pw\" \"$SIGNING/signing.keychain-db\"")" || ok=$?
    err="${err%$'\n'}"
    [[ $ok == 0 && -z "$err" ]] ||
        stop "the signing keychain in $SIGNING could not be opened (${err:-exit $ok}). Move $SIGNING away and run mac/setup.sh again; macOS will ask for permissions once more."
    codesign --force --options runtime --keychain "$SIGNING/signing.keychain-db" --sign "$SIGN_AS" "$@" || ok=$?
    security lock-keychain "$SIGNING/signing.keychain-db" || true
    return $ok
}

# The ids go into the program itself: what the two hold each other against must not lie anywhere another program could change it.
write_ids() {
    local certificate=nil models=nil
    [[ -z "$SIGN_PIN" ]] || certificate="\"$(tr A-F a-f <<<"$SIGN_PIN")\""
    [[ -z "$MODELS_FOLDER" ]] || models="\"$MODELS_FOLDER\""
    write_ids_file "$MAC/app/Sources/AgentCore/IdsLocal.swift" "$KEY_ITEM" ""
    write_ids_file "$MAC/voice/Sources/TalkCore/IdsLocal.swift" "$VOICE_KEY_ITEM" "    package static let models: String? = $models"$'\n'
}
write_ids_file() { # file, Keychain item, more
    local text="// Made by mac/scripts/common.sh from mac/local.env. Changes in here are lost.
#if LOCAL_IDS
package enum Ids {
    package static let app = \"$APP_ID\", voice = \"$VOICE_ID\"
    package static let key = \"$2\"
$3    package static let certificate: String? = $certificate
}
#endif"
    # Left alone when nothing changed, so that nothing is built again.
    [[ -f "$1" && "$(cat "$1")" == "$text" ]] || printf '%s\n' "$text" > "$1"
}
