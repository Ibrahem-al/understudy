# Read by setup.sh: the speech models and the library that runs them. Each comes from where its makers put it, always the same version, and is only used when its
# checksum is right. What they are and their licences: docs/THIRD_PARTY.md.
PHONON="$MAC/models/phonon/phonon-31m-en"
SPEAKERS="$MAC/models/speakers"
PARAKEET=parakeet-unified-en-0.6b-Q8_0.gguf PARAKEET_SIZE=731357568 PARAKEET_SUM=4b50b6dd862bf6e346929aaf4f5eaacec003bfa3f56462d6c874b41ef2f38795
COHERE=cohere-transcribe-2.0-Q8_0.gguf COHERE_SIZE=2352361856 COHERE_SUM=5541edf296d1c2eac72aa299d653ad750dc1161c8986e1a3df560c3f1507d9ca
NEMOTRON=Nemotron-3-Diarization-Q8_0.gguf NEMOTRON_SIZE=108664384 NEMOTRON_SUM=8bb6dbb3de10c94f2b413e83e0219f6a7c4a86e3a9be3074e2b46e17b9770028
VENDOR="$MAC/voice/VoiceEngine/Vendor"

size() { stat -f %z "$1" 2>/dev/null || echo 0; }
sum() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch() { # what it is, address, checksum, file. Goes on where it stopped
    local part="$4.part" had="" rc=0 code="" opts=(-fL --retry 3 --retry-delay 2 --connect-timeout 20)
    [[ -t 2 ]] && opts+=(--progress-bar) || opts+=(-sS)
    mkdir -p "$(dirname "$4")"
    if [[ -f "$4" && "$(sum "$4")" == "$3" ]]; then return; fi
    echo "  Downloading $1 …"
    if [[ ! -f "$part" || "$(sum "$part")" != "$3" ]]; then
        [[ ! -f "$part" ]] || had=1
        code="$(curl "${opts[@]}" -C - -w '%{http_code}' -o "$part" "$2")" || rc=$?
        # Start over only when the server rejects the range (33 or HTTP 416) or the finished sum is wrong.
        if [[ -n "$had" ]] && { [[ $rc == 33 || "$code" == 416 ]] || [[ $rc == 0 && "$(sum "$part")" != "$3" ]]; }; then
            rm -f "$part"; rc=0
            curl "${opts[@]}" -o "$part" "$2" || rc=$?
        fi
        if [[ $rc != 0 ]]; then
            [[ ! -f "$part" ]] || echo "  $1: kept what was downloaded so far; the next run goes on from there." >&2
            return 1
        fi
    fi
    if [[ "$(sum "$part")" != "$3" ]]; then rm -f "$part"; echo "  $1: the download isn't the file it should be, so it was thrown away." >&2; return 1; fi
    mv -f "$part" "$4"
}

# Where the voice will find Parakeet: its own folder first, then the one from mac/local.env. Prints nothing when it is nowhere.
parakeet() {
    local d
    for d in "$DATA/Models" "$MODELS_FOLDER"; do
        [[ -n "$d" && "$(size "$d/$PARAKEET")" == "$PARAKEET_SIZE" ]] && { echo "$d/$PARAKEET"; return; }
    done
    return 0
}
engine_version() { cat "$MAC/voice/scripts/build-engine.sh" "$VENDOR/transcribe-scratch-memory.patch" | shasum -a 256 | cut -d' ' -f1; }
has_engine() { [[ -d "$VENDOR/CTranscribe.xcframework" && -f "$VENDOR/Shaders/default.metallib" && "$(cat "$VENDOR/Shaders/made-from" 2>/dev/null)" == "$(engine_version)" ]]; }
has_phonon() { [[ -f "$PHONON/bundle.json" ]]; }
has_nemotron() { [[ "$(size "$SPEAKERS/$NEMOTRON")" == "$NEMOTRON_SIZE" ]]; }
has_ps4() { [[ -d "$SPEAKERS/PS4Separator4s.mlmodelc" && -d "$SPEAKERS/PS4Voice.mlmodelc" ]]; }
has_cohere() { [[ "$(size "$DATA/Models/$COHERE")" == "$COHERE_SIZE" ]]; }

get_models() {
    local hf=https://huggingface.co/handy-computer work
    if ! has_phonon; then
        fetch "the voice it speaks with (Phonon, 96 MB)" https://github.com/gradium-ai/xn-ptts/releases/download/v0.10.0/phonon-31m-en-coreml.zip \
            4019f3cda8e9922872243e5fdbcf33b359ff47f09b66050d7715f993450a4d14 "$MAC/models/phonon.zip" || stop "the voice model could not be downloaded. Try again later; what is there already stays."
        work="$(mktemp -d "$MAC/models/new.XXXXXX")"
        ditto -x -k "$MAC/models/phonon.zip" "$work" && [[ -f "$work/phonon-31m-en/bundle.json" ]] || stop "the voice model could not be unpacked."
        mkdir -p "$MAC/models/phonon"; rm -rf "$PHONON"; mv "$work/phonon-31m-en" "$PHONON"; rm -rf "$work" "$MAC/models/phonon.zip"
    fi
    has_nemotron || fetch "what tells people apart (Nemotron, 109 MB)" "$hf/Nemotron-3-Diarization-gguf/resolve/dfb4385f5adcd8a108821404b787dbf3835b4590/$NEMOTRON" \
        $NEMOTRON_SUM "$SPEAKERS/$NEMOTRON" || stop "the model that tells people apart could not be downloaded. Try again later; what is there already stays."
    # Without this one it hears two people who talk at the same time as one.
    if ! has_ps4; then
        if fetch "what separates people who talk at once (PS4, 50 MB)" https://github.com/Ibrahem-al/understudy/releases/download/models-1/ps4-coreml.zip \
            949e7d4ffb0775d84164689f3d4acad78075f9120f65613bd5cf8470738689f2 "$MAC/models/ps4.zip"; then
            work="$(mktemp -d "$MAC/models/new.XXXXXX")"
            ditto -x -k "$MAC/models/ps4.zip" "$work" || stop "the PS4 model could not be unpacked."
            rm -rf "$SPEAKERS"/PS4*.mlmodelc; mv "$work"/PS4*.mlmodelc "$SPEAKERS/"; rm -rf "$work" "$MAC/models/ps4.zip"
        else echo "  PS4 isn't there. The voice works without it, but takes people who talk at the same time for one."; fi
    fi
    if [[ -z "$(parakeet)" ]]; then
        fetch "what hears words (Parakeet, 731 MB)" "$hf/parakeet-unified-en-0.6b-gguf/resolve/843b1b175ace04f5a89d379c79e2518c0d065b25/$PARAKEET" \
            $PARAKEET_SUM "$DATA/Models/$PARAKEET" || stop "the model that hears words could not be downloaded. Run this again: it goes on where it stopped."
    fi
    if [[ "$BETTER_HEARING" != no ]] && ! has_cohere; then
        fetch "what hears names better (Cohere Transcribe 2.0, 2.35 GB; not with BETTER_HEARING=no in mac/local.env)" "$hf/cohere-transcribe-2.0-gguf/resolve/c5ee570b152bafdede71a08da15a10526d889209/$COHERE" \
            $COHERE_SUM "$DATA/Models/$COHERE" || echo "  Cohere Transcribe isn't there. The voice works without it, but hears names less well. The next run tries again."
    fi
}
