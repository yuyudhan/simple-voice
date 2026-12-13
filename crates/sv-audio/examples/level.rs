// FilePath: crates/sv-audio/examples/level.rs
//! Runs the dictation's input-level check and automatic gain over a folder of clips, so
//! scripts/eval/transcription-eval.sh can score the audio the app would transcribe:
//!
//!   level IN_DIR OUT_DIR
//!
//! Every 16 kHz mono PCM16 `.wav` in IN_DIR is written to OUT_DIR after the level fix, beside
//! copies of its `.txt` and `.terms` files. Prints one tab-separated row per clip: name, speech
//! level, noise floor and peak as recorded (dBFS), gain applied (dB), whether the input was too
//! quiet, the peak after the fix (dBFS) and the microseconds the fix took.
#![forbid(unsafe_code)]

use std::fs;
use std::io::{self, Write};
use std::path::Path;
use std::process::ExitCode;
use std::time::Instant;

fn peak_dbfs(samples: &[i16]) -> f32 {
    let peak = samples
        .iter()
        .map(|sample| i32::from(*sample).unsigned_abs())
        .max()
        .unwrap_or(0);
    if peak == 0 {
        return f32::NEG_INFINITY;
    }
    20.0 * (peak as f32 / 32_768.0).log10()
}

fn run(input: &Path, output: &Path) -> io::Result<()> {
    fs::create_dir_all(output)?;
    let mut clips: Vec<_> = fs::read_dir(input)?
        .map(|entry| entry.map(|entry| entry.path()))
        .collect::<io::Result<_>>()?;
    clips.retain(|path| path.extension().is_some_and(|extension| extension == "wav"));
    clips.sort();
    let mut out = io::stdout().lock();
    writeln!(
        out,
        "clip\tspeech_dbfs\tfloor_dbfs\tpeak_dbfs\tgain_db\ttoo_quiet\tfixed_peak_dbfs\tmicros"
    )?;
    for clip in clips {
        let mut samples = sv_audio::decode_wav(&fs::read(&clip)?)
            .map_err(|error| io::Error::other(format!("{}: {error}", clip.display())))?;
        let started = Instant::now();
        let fix = sv_audio::fix_level(&mut samples);
        let micros = started.elapsed().as_micros();
        let Some(name) = clip.file_name() else {
            continue;
        };
        fs::write(output.join(name), sv_audio::encode_wav(&samples))?;
        for sidecar in ["txt", "terms"] {
            let source = clip.with_extension(sidecar);
            if source.is_file() {
                fs::copy(&source, output.join(name).with_extension(sidecar))?;
            }
        }
        writeln!(
            out,
            "{}\t{:.1}\t{:.1}\t{:.1}\t{:.1}\t{}\t{:.1}\t{micros}",
            name.to_string_lossy(),
            fix.speech_dbfs,
            fix.floor_dbfs,
            fix.peak_dbfs,
            fix.gain_db,
            fix.too_quiet,
            peak_dbfs(&samples),
        )?;
    }
    Ok(())
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let (Some(input), Some(output)) = (args.first(), args.get(1)) else {
        eprintln!("usage: level IN_DIR OUT_DIR");
        return ExitCode::from(2);
    };
    match run(Path::new(input), Path::new(output)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("level: {error}");
            ExitCode::FAILURE
        }
    }
}
