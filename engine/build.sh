#!/usr/bin/env bash
# FilePath: engine/build.sh
# Builds the engine helper and installs it where Tauri expects the sidecar:
# src-tauri/binaries/simple-voice-engine-<target-triple> (bundle.externalBin naming rule).
#   macOS: the Swift helper in engine/, next to llama.framework (llama.cpp ships only as a
#          dynamic framework; tauri.conf.json bundles it).
#   Linux: the Rust helper in engine-linux/ (whisper.cpp, linked statically).
#
# Usage: engine/build.sh [debug|release]   (default: debug)
set -euo pipefail

configuration="${1:-debug}"
case "$configuration" in
    debug | release) ;;
    *)
        echo "usage: $0 [debug|release]" >&2
        exit 2
        ;;
esac

engine_dir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$engine_dir/.." && pwd)"
binaries="$root/src-tauri/binaries"
mkdir -p "$binaries"

if [ "$(uname -s)" = "Linux" ]; then
    triple="$(rustc -vV | sed -n 's/^host: //p')"
    target="$binaries/simple-voice-engine-$triple"
    profile_flag=()
    if [ "$configuration" = "release" ]; then
        profile_flag=(--release)
    fi
    SQLX_OFFLINE=true cargo build --manifest-path "$root/Cargo.toml" "${profile_flag[@]}" \
        -p simple-voice-engine-linux --bin simple-voice-engine
    cp "$root/target/$configuration/simple-voice-engine" "$target"
    chmod 755 "$target"
    echo "installed $target ($configuration)"
    exit 0
fi

target="$binaries/simple-voice-engine-aarch64-apple-darwin"

# TinyASR is a pinned git dependency of engine/tinyasr. The first build fetches its repository,
# about 2 GB because models are kept in it; the git CLI does that far faster than cargo's own client.
MACOSX_DEPLOYMENT_TARGET=14.0 CARGO_NET_GIT_FETCH_WITH_CLI=true \
    cargo build --manifest-path "$engine_dir/tinyasr/Cargo.toml" \
    --target-dir "$root/target" --release --locked
# Only TinyASR's C functions stay visible. FluidAudio's prebuilt text-processing library carries its
# own copy of the Rust runtime, and a build with Swift's native build system (Xcode 26) fails on a
# runtime symbol that both libraries define.
clang -r -nostdlib -target arm64-apple-macos14.0 -Wl,-all_load \
    -Wl,-exported_symbol,'_tinyasr_*' -Wl,-exported_symbol,'_tinylid_*' \
    "$root/target/release/libsv_tinyasr.a" -o "$root/target/release/sv_tinyasr.o"
libtool -static -o "$binaries/libsv_tinyasr.a" "$root/target/release/sv_tinyasr.o"

swift build --package-path "$engine_dir" -c "$configuration" --arch arm64 --product simple-voice-engine
bin_dir="$(swift build --package-path "$engine_dir" -c "$configuration" --arch arm64 --show-bin-path)"

cp "$bin_dir/simple-voice-engine" "$target"
chmod 755 "$target"
# ditto keeps the framework's version symlinks intact.
rm -rf "$binaries/llama.framework"
ditto "$bin_dir/llama.framework" "$binaries/llama.framework"
echo "installed $target and $binaries/llama.framework ($configuration)"
