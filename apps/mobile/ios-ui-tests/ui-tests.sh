#!/usr/bin/env bash
# FilePath: apps/mobile/ios-ui-tests/ui-tests.sh
# Builds the tests and runs them against a built app in a new, empty simulator (simulator.sh).
#
# Usage: ui-tests.sh <Simple Voice.app> <results folder> [test ...]
#   test: a target, class or method as xcodebuild names it, e.g. KeyboardUITests/ViewsUITests.
# Left out: MicrophoneUITests, which need the Groq stand-in only CI builds into the app, and
# VoiceModelUITests, which voice-models.sh runs.
set -euo pipefail

if [ -z "${SIMULATOR:-}" ]; then
    exec "$(dirname "$0")/simulator.sh" --erase "$0" "$@"
fi
app="$(cd "$1" && pwd)"
mkdir -p "$2"
results="$(cd "$2" && pwd)"
shift 2
cd "$(dirname "$0")"
bundle="dev.yuyudhan.simplevoice.mobile"
ui="KeyboardUITests"
if [ $# -eq 0 ]; then
    # Setup comes first: the others need the keyboard it adds.
    set -- SvSharedTests KeyboardTests RecorderTests "$ui/SetupUITests" "$ui/ViewsUITests" \
        "$ui/SettingsUITests" "$ui/DictionaryUITests" "$ui/PillUITests" "$ui/LockScreenUITests" "$ui/ReadyUITests" \
        "$ui/LongDictationUITests"
fi

xcodebuild_tests() {
    xcodebuild "$@" -project KeyboardUITests.xcodeproj -scheme KeyboardUITests \
        -destination "id=$SIMULATOR" -derivedDataPath "$results/build"
}

xcodegen generate --quiet
xcodebuild_tests build-for-testing -quiet
xcrun simctl spawn "$SIMULATOR" defaults write com.apple.keyboard.preferences \
    DidShowContinuousPathIntroduction -bool true
xcrun simctl install "$SIMULATOR" "$app"

failed=0
for test in "$@"; do
    case "$test" in
        "$ui"/LockScreen* | "$ui"/Ready* | "$ui"/LongDictation*)
            xcrun simctl privacy "$SIMULATOR" grant microphone "$bundle" ;;
    esac
    name="${test//\//-}"
    rm -rf "$results/$name.xcresult"
    if xcodebuild_tests test-without-building -parallel-testing-enabled NO -only-testing:"$test" \
        -resultBundlePath "$results/$name.xcresult" >"$results/$name.log" 2>&1; then
        echo "passed: $test"
    else
        failed=1
        echo "FAILED: $test ($results/$name.log)"
        grep -E "error:|failed" "$results/$name.log" | cut -c1-600 || true
    fi
done
exit "$failed"
