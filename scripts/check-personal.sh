#!/bin/bash
# Looks for what must not get into the repo: keys, email addresses, home folders, and the name of whoever runs it.
# scripts/check-personal.sh [--staged]   Ends with 1 when it found something.
set -uo pipefail
CDPATH= cd "$(dirname "$0")/.."
if [[ "${1:-}" == --staged ]]; then files() { git diff --cached --name-only --diff-filter=ACMR -z; }; else files() { git ls-files -z --cached --others --exclude-standard; }; fi
found=0
look() { # what it is, pattern, [what is fine]
    local r; r="$(files | xargs -0 grep -nIE -- "$2" /dev/null 2>/dev/null | grep -v '^scripts/check-personal.sh:' | grep -vE -- "${3:-^$}")"
    [[ -z "$r" ]] || { echo "== $1"; cut -c1-220 <<<"$r"; found=1; }
}
look "a key" 'sk-ant-[A-Za-z0-9]|gh[pousr]_[A-Za-z0-9]{20}|github_pat_[A-Za-z0-9]|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30}|hf_[A-Za-z0-9]{20}|BEGIN [A-Z ]*PRIVATE KEY'
look "an email address" '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}' '@([A-Za-z0-9.-]+\.)?example(\.[a-z]+)?|users\.noreply\.github\.com|git@github\.com|noreply@'
look "a home folder" '(/Users/|/home/|C:\\+Users\\+)[A-Za-z0-9._-]+' '/Users/(x|me|you|ada|alice|bob|runner|Shared|name|NAME|USER)([^A-Za-z0-9]|$)|/home/(x|me|you|ada|runner)([^A-Za-z0-9]|$)|[a-z0-9-]\.[a-z]+/(Users|home)/'
me="$(id -un 2>/dev/null)"; [[ ${#me} -ge 4 && "$me" != runner && "$me" != root ]] && look "your user name" "(^|[^A-Za-z])$me([^A-Za-z]|\$)" "github\.com/$me"
[[ $found == 0 ]] && echo "Nothing found. This doesn't see everything: also read what you add."
exit $found
