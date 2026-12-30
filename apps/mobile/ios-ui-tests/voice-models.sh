#!/usr/bin/env bash
# FilePath: apps/mobile/ios-ui-tests/voice-models.sh
# Runs one voice model in the iPhone simulator: chooses it in the app (which downloads it), then
# transcribes a fixed recording twice with the app cut off from the network and no Groq key.
# Prints the text, the time each run took and the app's peak memory. Simulator figures: the Mac's
# processor, not a phone's.
#
# Usage: voice-models.sh <simulator name or id> "<model name>" <recording.wav> <results folder>
# The app must be installed in the simulator, which simulator.sh starts and shuts down. Needs Xcode
# and xcodegen.
set -euo pipefail

if [ -z "${SIMULATOR:-}" ]; then
    exec "$(dirname "$0")/simulator.sh" --device "$1" "$0" "$@"
fi
device="$SIMULATOR"
model="$2"
wav="$(cd "$(dirname "$3")" && pwd)/$(basename "$3")"
mkdir -p "$4"
results="$(cd "$4" && pwd)"
cd "$(dirname "$0")"
bundle="dev.yuyudhan.simplevoice.mobile"
slug="${model//[^A-Za-z0-9]/-}"

xcodegen generate --quiet
xcodebuild build-for-testing -project KeyboardUITests.xcodeproj -scheme KeyboardUITests \
    -destination "id=$device" -derivedDataPath "$results/build" -quiet

sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun clang -dynamiclib -target arm64-apple-ios17.0-simulator -isysroot "$sdk" \
    -framework Network no-network.c -o "$results/no-network.dylib"
codesign --force --sign - "$results/no-network.dylib"

run_test() {
    rm -rf "$results/$slug-$1.xcresult"
    TEST_RUNNER_MODEL="$model" TEST_RUNNER_NO_NETWORK="$results/no-network.dylib:$TEST_SUPPORT" \
        xcodebuild test-without-building -project KeyboardUITests.xcodeproj \
        -scheme KeyboardUITests -destination "id=$device" -derivedDataPath "$results/build" \
        -parallel-testing-enabled NO -only-testing:"KeyboardUITests/VoiceModelUITests/$1" \
        -resultBundlePath "$results/$slug-$1.xcresult" >"$results/$slug-$1.log" 2>&1 ||
        { grep -E "error:|failed" "$results/$slug-$1.log" | cut -c1-600; return 1; }
}

# The database exists, and the setup guide is out of the way, after the first launch.
xcrun simctl launch "$device" "$bundle" >/dev/null
data="$(xcrun simctl get_app_container "$device" "$bundle" data)/Library/Application Support/$bundle"
db="$data/simple-voice.db"
for _ in $(seq 60); do
    if [ -f "$db" ] && sqlite3 "$db" "SELECT 1 FROM settings LIMIT 1" >/dev/null 2>&1; then break; fi
    sleep 1
done
xcrun simctl terminate "$device" "$bundle" 2>/dev/null || true
sqlite3 "$db" "INSERT OR REPLACE INTO settings (key, value) VALUES ('onboardingComplete', 'true');"
if [ -n "$(find "$data" -name 'groq*' -print -quit)" ]; then
    echo "a Groq key is saved in this simulator; use one without" >&2
    exit 1
fi

run_test test1_theModelDownloadsAndIsChosen
echo "chosen: $(sqlite3 "$db" "SELECT value FROM settings WHERE key = 'phoneModel'")"

xcrun simctl terminate "$device" "$bundle" 2>/dev/null || true
mkdir -p "$data/audio"
sqlite3 "$db" "DELETE FROM history;"
for take in 1 2; do
    cp "$wav" "$data/audio/take-$take.wav"
    sqlite3 "$db" "INSERT INTO history (created_at, status, raw_text, final_text, error, model,
        style, audio_ms, latency_ms, word_count, dictionary_fixes, words_corrected, app_category,
        audio_path) VALUES ($(date +%s)000 + $take, 'failed', '', '', 'waiting', 'groq-whisper',
        'formal', 0, 0, 0, 0, 0, 'other', '$data/audio/take-$take.wav');"
done

# The app's highest physical footprint while it transcribes, as the system counts it, and its
# internet sockets: there must be none.
sampling="$results/$slug-sampling"
touch "$sampling"
trap 'rm -f "$sampling"' EXIT
(
    while [ -e "$sampling" ] && sleep 0.3; do
        pid="$(pgrep -f "$device.*Simple Voice.app/Simple Voice" | head -1)" || continue
        /usr/bin/footprint -p "$pid" | grep phys_footprint_peak || true
        /usr/sbin/lsof -nP -a -i -p "$pid" | grep "$pid" || true
    done
) >"$results/$slug-samples.txt" 2>/dev/null &
run_test test2_aRecordingIsTranscribedWithoutANetwork
rm -f "$sampling"
wait
sqlite3 -separator ' | ' "$db" \
    "SELECT status, model, transcribe_ms || ' ms', raw_text FROM history ORDER BY transcribe_ms DESC;"
echo "memory:$(grep phys_footprint_peak "$results/$slug-samples.txt" | tail -1)"
echo "internet sockets seen: $(grep -vc phys_footprint_peak "$results/$slug-samples.txt" || true)"
