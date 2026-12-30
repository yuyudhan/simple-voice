#!/usr/bin/env bash
# FilePath: apps/mobile/ios-ui-tests/simulator.sh
# Runs a command with an iPhone simulator, the only way to use one on a Mac somebody works on:
# one simulator at a time on the whole Mac (others wait), shut down however the command ends, and
# no crash window on the desktop. A crash fails the run and is printed instead.
#
# Usage: simulator.sh [options] <command> [arguments]
#   --device <name or id>   a simulator you keep, e.g. with a voice model in it (default: sv-tests)
#   --erase                 start as a new phone
#   --real-microphone       record from the Mac instead of the made-up tone apps hear otherwise
# The command finds the simulator's id in SIMULATOR and the library its apps load in TEST_SUPPORT.
set -euo pipefail

device="sv-tests"
erase=""
microphone="stand-in"
while [[ "${1:-}" == --* ]]; do
    case "$1" in
        --device) device="${2:?--device needs a name or id}"; shift ;;
        --erase) erase=1 ;;
        --real-microphone) microphone="real" ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
    shift
done
[ $# -gt 0 ] || { sed -n '3,11s/^# *//p' "$0" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
crash_reports="$HOME/Library/Logs/DiagnosticReports"

# Held by this shell and the guard below, however they end; other children do not get it.
exec 9>"$(getconf DARWIN_USER_TEMP_DIR)simple-voice-simulator.lock"
if ! /usr/bin/lockf -s -t 0 9; then
    echo "another simulator run is going on; waiting for it" >&2
    # Not a plain `lockf 9`: on a descriptor it keeps a processor core busy while it waits.
    until /usr/bin/lockf -s -t 0 9; do sleep 5 9>&-; done
fi

simulator_id() {
    xcrun simctl list devices available -j | jq -r --arg device "$device" \
        'first(.devices[][] | select(.name == $device or .udid == $device) | .udid) // empty'
}
SIMULATOR="$(simulator_id)"
if [ -z "$SIMULATOR" ]; then
    [ "$device" = "sv-tests" ] || { echo "no simulator $device" >&2; exit 2; }
    SIMULATOR="$(xcrun simctl create "$device" "iPhone 18 Pro Max")"
fi
export SIMULATOR

# Somebody's simulator started by hand is theirs to shut down.
others_booted() {
    xcrun simctl list devices booted -j |
        jq -r --arg ours "$SIMULATOR" '.devices[][] | select(.udid != $ours) | .name'
}
for ((minute = 0; ; minute++)); do
    others="$(others_booted)"
    [ -n "$others" ] || break
    [ "$minute" -lt 60 ] || { echo "still running after an hour: $others" >&2; exit 1; }
    [ "$minute" -gt 0 ] || echo "waiting for another simulator to shut down: $others" >&2
    sleep 60
done

work="$(mktemp -d -t simple-voice-simulator)"
mkdir "$work/crashes"
command=""
finish() {
    trap - EXIT
    trap '' INT TERM HUP
    [ -z "$command" ] || kill "$command" 2>/dev/null || true
    xcrun simctl shutdown "$SIMULATOR" 2>/dev/null 9>&- || true
    rm -rf "$work"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# A run that is killed outright cleans nothing up, so a process of its own waits for the end of this
# one. It keeps the lock until the simulator is off, or it could shut down the next run's.
/usr/bin/perl -MPOSIX=setsid -e 'fork and exit; setsid; exec @ARGV' /bin/bash -c '
    while kill -0 "$1" 2>/dev/null; do sleep 1; done
    xcrun simctl shutdown "$2" 9>&-
    rm -rf "$3"
' simulator-guard "$$" "$SIMULATOR" "$work" </dev/null >/dev/null 2>&1

export TEST_SUPPORT="$work/test-support.dylib"
xcrun clang -dynamiclib -fobjc-arc -Wall -target arm64-apple-ios17.0-simulator \
    -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" -framework Foundation \
    "$here/test-support.m" -o "$TEST_SUPPORT"
codesign --force --sign - "$TEST_SUPPORT" 2>/dev/null

# Left running by a run that was killed.
xcrun simctl shutdown "$SIMULATOR" 2>/dev/null || true
[ -z "$erase" ] || xcrun simctl erase "$SIMULATOR"
xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null 9>&-
set_for_apps() { xcrun simctl spawn "$SIMULATOR" launchctl setenv "$1" "$2"; }
set_for_apps SV_CRASH_NOTES "$work/crashes"
[ "$microphone" = "real" ] || set_for_apps SV_STAND_IN_MICROPHONE 1
set_for_apps DYLD_INSERT_LIBRARIES "$TEST_SUPPORT"

# In the background, so that a signal to this script ends it at once.
touch "$work/started"
"$@" 9>&- &
command=$!
status=0
wait "$command" || status=$?
command=""

# What the library cannot catch (iOS stopping an app that hangs) still leaves a report.
sleep 3
find "$crash_reports" -maxdepth 1 -newer "$work/started" \
    \( -name 'Simple Voice*.ips' -o -name 'SimpleVoice*.ips' -o -name 'Keyboard*.ips' \) \
    -exec grep -l launchd_sim {} + >"$work/reports" || true
if [ -s "$work/reports" ] || [ -n "$(ls "$work/crashes")" ]; then
    echo "CRASHED:" >&2
    cat "$work/reports" >&2
    find "$work/crashes" -type f -exec cat {} + >&2
    [ "$status" -ne 0 ] || status=1
fi
finish
exit "$status"
