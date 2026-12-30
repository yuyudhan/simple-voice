#!/usr/bin/env bash
# FilePath: scripts/eval/make-level-clips.sh
# Builds the input-level clip set transcription-eval.sh reads: every sentence of
# scripts/eval/level-corpus.tsv spoken once (Rishi and Lekha, the Indian-accented voices, taking
# turns) and rendered at three input levels, so each sentence is heard quiet, normal and loud:
#
#   <out>/quiet-<id>-<voice>    speech RMS -44, -52 or -60 dBFS (input volume turned down, a far
#                               mic); the -60 clips peak under the app's -40 dBFS silence
#                               threshold
#   <out>/normal-<id>-<voice>   speech RMS -26, -23 or -20 dBFS (close to a laptop mic)
#   <out>/loud-<id>-<voice>     peaks at -0.5 dBFS (input volume at its top)
#
# Each clip carries a pink-noise floor 48 dB under its speech (a laptop mic in a quiet room; the
# input volume turns the mic's hiss down with the voice), never under -90 dBFS (the converter's
# own floor), so the quietest clips have the poorer signal-to-noise ratio a real one has.
# 20 sentences give 60 clips, 16 kHz mono PCM16, with the expected text in `<same>.txt`.
# Output is repeatable (`sox -R`).
#
# Usage: scripts/eval/make-level-clips.sh --out DIR [--corpus FILE]
set -euo pipefail

out=""
corpus="$(cd "$(dirname "$0")" && pwd)/level-corpus.tsv"
floor_under_speech_db=48
lowest_floor_db=-90
quiet_db=(-44 -52 -60)
normal_db=(-26 -23 -20)
loud_peak_db=-0.5

while (($# > 0)); do
    case "$1" in
    --out)
        out="$2"
        shift 2
        ;;
    --corpus)
        corpus="$2"
        shift 2
        ;;
    *)
        echo "unknown argument: $1" >&2
        exit 2
        ;;
    esac
done
[[ -n "$out" ]] || {
    echo "usage: $0 --out DIR [--corpus FILE]" >&2
    exit 2
}
for tool in say sox soxi awk; do
    command -v "$tool" >/dev/null || {
        echo "missing required tool: $tool" >&2
        exit 1
    }
done
mkdir -p "$out"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Whole-file RMS in dBFS.
rms_db() {
    sox "$1" -n stat 2>&1 | awk '/^RMS +amplitude/ { printf "%.2f\n", 20 * log($3) / log(10) }'
}

# Scales `$1` so its RMS is `$3` dBFS, into float `$2`.
set_rms() {
    local current
    current=$(rms_db "$1")
    sox -R "$1" -e floating-point "$2" gain "$(awk -v t="$3" -v c="$current" 'BEGIN { print t - c }')"
}

# Mixes a noise floor under float speech `$1` (48 dB under it, at least -90 dBFS) and writes
# 16 kHz mono PCM16 `$2`.
with_floor() {
    local seconds floor
    seconds=$(soxi -D "$1")
    floor=$(awk -v s="$(rms_db "$1")" -v d="$floor_under_speech_db" -v l="$lowest_floor_db" \
        'BEGIN { f = s - d; print (f < l ? l : f) }')
    sox -R -n -r 16000 -c 1 -e floating-point "$work/pink.wav" synth "$seconds" pinknoise
    set_rms "$work/pink.wav" "$work/floor.wav" "$floor"
    sox -R -m -v 1 "$1" -v 1 "$work/floor.wav" -b 16 -e signed-integer "$2"
}

index=0
while IFS=$'\t' read -r id text; do
    [[ -z "$id" || "$id" == \#* ]] && continue
    voice=Rishi
    ((index % 2 == 1)) && voice=Lekha
    name="${id}-$(tr '[:upper:]' '[:lower:]' <<<"$voice")"
    say -v "$voice" -o "$work/say.aiff" -- "$text"
    sox -R "$work/say.aiff" -r 16000 -c 1 -e floating-point "$work/speech.wav"

    set_rms "$work/speech.wav" "$work/quiet.wav" "${quiet_db[index % 3]}"
    with_floor "$work/quiet.wav" "$out/quiet-$name.wav"
    set_rms "$work/speech.wav" "$work/normal.wav" "${normal_db[index % 3]}"
    with_floor "$work/normal.wav" "$out/normal-$name.wav"
    sox -R "$work/speech.wav" -e floating-point "$work/loud.wav" gain -n "$loud_peak_db"
    with_floor "$work/loud.wav" "$out/loud-$name.wav"

    for level in quiet normal loud; do
        printf '%s\n' "$text" >"$out/$level-$name.txt"
    done
    index=$((index + 1))
done <"$corpus"

echo "$(find "$out" -name '*.wav' | wc -l | tr -d ' ') clips in $out" >&2
