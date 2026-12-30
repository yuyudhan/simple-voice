#!/usr/bin/env bash
# FilePath: scripts/release/check-ios-groups.sh
# Fails unless a signed iPhone build lets the app and its keyboard share data: both must be signed
# with the App Group and the shared keychain group, their profiles must allow both, and Info.plist
# must name the keychain group. A build without them still passes the simulator and App Store Connect,
# and then the keyboard cannot reach the app. Prints group names only.
# Usage: check-ios-groups.sh <app.ipa | app.xcarchive | App.app>
set -euo pipefail

app_group=group.dev.yuyudhan.simplevoice.mobile
shared=dev.yuyudhan.simplevoice.shared

[ $# -eq 1 ] || { echo "usage: $0 <app.ipa | app.xcarchive | App.app>" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

case "$1" in
    *.ipa) unzip -q "$1" -d "$work/ipa"; apps=("$work"/ipa/Payload/*.app) ;;
    *.xcarchive) apps=("$1"/Products/Applications/*.app) ;;
    *) apps=("$1") ;;
esac
app="${apps[0]}"
[ -d "$app" ] || { echo "check-ios-groups: no app in $1" >&2; exit 1; }

failed=0
fail() { echo "check-ios-groups: $1" >&2; failed=1; }

# has <plist> <key> <value>: whether the array `key` lists exactly `value`.
has() {
    plutil -extract "$2" json -o - "$1" 2>/dev/null | jq -e --arg value "$3" 'index($value) != null' >/dev/null
}

check() {
    local bundle=$1 name team ent profile
    name="$(basename "$bundle")"
    ent="$work/$name.entitlements" profile="$work/$name.profile"
    if ! codesign --verify --strict "$bundle" 2>/dev/null; then
        fail "$name: not validly signed"
        return
    fi
    codesign -d --entitlements - --xml "$bundle" >"$ent" 2>/dev/null || true
    team="$(codesign -dv "$bundle" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
    local groups='com\.apple\.security\.application-groups'
    has "$ent" "$groups" "$app_group" || fail "$name: signature lacks $app_group"
    has "$ent" keychain-access-groups "$team.$shared" || fail "$name: signature lacks $team.$shared"
    if ! security cms -D -i "$bundle/embedded.mobileprovision" >"$profile" 2>/dev/null; then
        fail "$name: no readable profile"
        return
    fi
    has "$profile" "Entitlements.$groups" "$app_group" || fail "$name: profile lacks $app_group"
    has "$profile" Entitlements.keychain-access-groups "$team.*" ||
        has "$profile" Entitlements.keychain-access-groups "$team.$shared" ||
        fail "$name: profile lacks $team.$shared"
    [ "$(plutil -extract SVKeychainGroup raw "$bundle/Info.plist" 2>/dev/null)" = "$team.$shared" ] ||
        fail "$name: Info.plist SVKeychainGroup is not $team.$shared"
}

check "$app"
check "$app/PlugIns/SimpleVoiceKeyboard.appex"
[ "$failed" -eq 0 ] || exit 1
echo "check-ios-groups: app and keyboard share $app_group and the keychain group $shared"
