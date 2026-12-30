// FilePath: apps/mobile/plugins/sv-native/build.rs
#![forbid(unsafe_code)]

use std::path::{Path, PathBuf};

// No commands: the web view never calls this plugin; only the app's Rust code does.
const COMMANDS: &[&str] = &[];

fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("ios") {
        link_speech_engine();
    }
    tauri_plugin::Builder::new(COMMANDS)
        .ios_path("ios")
        .android_path("android")
        .build();
}

/// The iPhone's speech models are the desktop engine's (ios/Package.swift links its folders) and
/// need TinyASR's library. Tauri builds that before cargo (tauri.ios.conf.json): cargo cannot
/// build into its own target folder from here.
fn link_speech_engine() {
    let root =
        PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap_or_default()).join("../../../..");
    for source in [
        "engine/Sources/EngineCore",
        "engine/Sources/SimpleVoiceEngine/Speech",
        "engine/Sources/SimpleVoiceEngine/AppleSpeech.swift",
        "engine/Sources/SimpleVoiceEngine/Streaming.swift",
    ] {
        rerun_if_changed(&root.join(source));
    }
    let triple = std::env::var("TARGET").unwrap_or_default();
    let folder = root.join("target/tinyasr").join(&triple);
    let library = folder.join("libsv_tinyasr.a");
    rerun_if_changed(&library);
    if !library.is_file() {
        println!("cargo::error=run engine/tinyasr/build.sh {triple} first");
        return;
    }
    println!("cargo::rustc-link-search=native={}", folder.display());
    println!("cargo::rustc-link-lib=static=sv_tinyasr");
    // FluidAudio's clustering code is C++.
    println!("cargo::rustc-link-lib=c++");
}

fn rerun_if_changed(path: &Path) {
    println!("cargo::rerun-if-changed={}", path.display());
}
