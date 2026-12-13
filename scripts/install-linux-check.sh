#!/usr/bin/env bash
# FilePath: scripts/install-linux-check.sh
# Checks install-linux.sh's dependency check against a stubbed dpkg-query: the GTK package
# passes under either its old name (libgtk-3-0) or its 64-bit time_t name (libgtk-3-0t64), a
# package left as config files only counts as missing, and a missing GTK still fails with the
# apt command to run. Runs on any system; `just test` runs it.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The installer minus its last line (`main "$@"`), so sourcing it defines the functions only.
sed '$d' "${root}/scripts/install-linux.sh" >"${work}/installer.sh"
mkdir "${work}/bin"
# Reports `install ok installed` for the packages in $STUB_INSTALLED, `deinstall ok
# config-files` for those in $STUB_CONFIG_ONLY, and an unknown package otherwise.
cat >"${work}/bin/dpkg-query" <<'STUB'
#!/bin/sh
name="$(printf '%s\n' "$@" | sed -n '$p')"
for p in $STUB_INSTALLED; do
    [ "$p" = "$name" ] && { echo "install ok installed"; exit 0; }
done
for p in ${STUB_CONFIG_ONLY:-}; do
    [ "$p" = "$name" ] && { echo "deinstall ok config-files"; exit 0; }
done
echo "dpkg-query: no packages found matching $name" >&2
exit 1
STUB
chmod +x "${work}/bin/dpkg-query"

base="libwebkit2gtk-4.1-0 libayatana-appindicator3-1 xdotool x11-utils xclip wl-clipboard pulseaudio-utils libsecret-tools"
failures=0

# expect NAME WANT_STATUS WANT_TEXT INSTALLED [CONFIG_ONLY]
expect() {
    local status=0 output
    output="$(PATH="${work}/bin:${PATH}" STUB_INSTALLED="$4" STUB_CONFIG_ONLY="${5:-}" \
        sh -c '. "$1"; check_dependencies' sh "${work}/installer.sh" 2>&1)" || status=$?
    if [ "$status" = "$2" ] && { [ -z "$3" ] || [[ "$output" == *"$3"* ]]; }; then
        echo "ok   $1"
    else
        echo "FAIL $1: status ${status} (want $2), output: ${output}"
        failures=$((failures + 1))
    fi
}

expect "only libgtk-3-0t64 installed" 0 "" "${base} libgtk-3-0t64"
expect "t64 installed, old name left as config files" 0 "" "${base} libgtk-3-0t64" "libgtk-3-0"
expect "only libgtk-3-0 installed" 0 "" "${base} libgtk-3-0"
expect "no GTK installed" 1 "needs system libraries first: sudo apt install libgtk-3-0;" "${base}"

[ "$failures" = 0 ] || { echo "install-linux check: ${failures} failed"; exit 1; }
echo "install-linux check: all passed"
