#!/usr/bin/env bash
# FilePath: engine/tinyasr/build.sh
# Builds TinyASR as the static library target/tinyasr/<triple>/libsv_tinyasr.a, which the macOS
# helper (engine/build.sh) and the iPhone app (apps/mobile/plugins/sv-native/build.rs) link.
#
# Usage: engine/tinyasr/build.sh <aarch64-apple-darwin | aarch64-apple-ios | aarch64-apple-ios-sim>...
#   Without a triple: the one Tauri is building the iPhone app for, else both iPhone ones.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
# Part of every Rust toolchain on a Mac.
objcopy="$(rustc --print sysroot)/lib/rustlib/aarch64-apple-darwin/bin/rust-objcopy"

build() {
    local triple="$1" sdk target
    case "$triple" in
        aarch64-apple-darwin) sdk=macosx target=arm64-apple-macos14.0 ;;
        aarch64-apple-ios) sdk=iphoneos target=arm64-apple-ios17.0 ;;
        aarch64-apple-ios-sim) sdk=iphonesimulator target=arm64-apple-ios17.0-simulator ;;
        *)
            echo "$0: no TinyASR build for $triple" >&2
            exit 2
            ;;
    esac
    local built="$root/target/$triple/release" out="$root/target/tinyasr/$triple"
    # A pinned git dependency. The first build fetches its repository, about 2 GB because models
    # are kept in it; the git CLI does that far faster than cargo's own client.
    MACOSX_DEPLOYMENT_TARGET=14.0 IPHONEOS_DEPLOYMENT_TARGET=17.0 CARGO_NET_GIT_FETCH_WITH_CLI=true \
        cargo build --manifest-path "$root/engine/tinyasr/Cargo.toml" \
        --target-dir "$root/target" --target "$triple" --release --locked
    mkdir -p "$out"
    # Only TinyASR's C functions stay visible. FluidAudio's prebuilt text-processing library and
    # the iPhone app itself carry their own copies of the Rust runtime, and a link fails on a
    # runtime symbol that two libraries define (Swift's native build system, Xcode 26).
    xcrun --sdk "$sdk" clang -r -nostdlib -target "$target" -Wl,-all_load \
        -Wl,-exported_symbol,'_tinyasr_*' -Wl,-exported_symbol,'_tinylid_*' \
        "$built/libsv_tinyasr.a" -o "$out/sv_tinyasr.o"
    # TinyASR aborts on a panic, so nothing unwinds through it. Its unwind tables would name a second
    # Rust personality routine in the iPhone app, and with C++'s and Objective-C's that is one more
    # than the linker can encode.
    "$objcopy" --remove-section __LD,__compact_unwind --remove-section __TEXT,__eh_frame \
        "$out/sv_tinyasr.o"
    xcrun --sdk "$sdk" libtool -static -o "$out/libsv_tinyasr.a" "$out/sv_tinyasr.o"
}

if [ "$#" -eq 0 ]; then
    case "${TAURI_ENV_TARGET_TRIPLE:-}" in
        aarch64-apple-ios*) set -- "$TAURI_ENV_TARGET_TRIPLE" ;;
        *) set -- aarch64-apple-ios aarch64-apple-ios-sim ;;
    esac
fi
for triple in "$@"; do
    build "$triple"
done
