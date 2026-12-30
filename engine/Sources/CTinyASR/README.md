<!-- FilePath: engine/Sources/CTinyASR/README.md -->

# CTinyASR

The C headers of [TinyASR](https://github.com/dkaraush/tinyasr) (Apache-2.0, see `LICENSE`),
copied unchanged from the commit `engine/tinyasr/Cargo.toml` pins, for the Swift helper to import. The
code behind them is `libsv_tinyasr.a`, built from that crate by `engine/build.sh`. When the pinned
commit changes, copy `include/tinyasr.h` and `include/tinylid.h` again.
