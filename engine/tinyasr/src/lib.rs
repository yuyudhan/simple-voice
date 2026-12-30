// FilePath: engine/tinyasr/src/lib.rs
//! Carries TinyASR's C API (`tinyasr.h`, `tinylid.h`) into one static library for the helper.

#![forbid(unsafe_code)]

pub use tinyasr::*;
