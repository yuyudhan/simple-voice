// FilePath: crates/sv-audio/src/level.rs
//! The input-level check and automatic gain a finished dictation goes through before it is
//! transcribed.
//!
//! A low input volume or a distant microphone records speech far below the level the speech
//! models were trained on. The whole clip is measured once, after recording (so nothing here
//! adds latency while speaking or depends on audio not yet heard): speech is the loudest quarter
//! of its 20 ms frames, the noise floor the quietest tenth. A clip whose speech sits well under a
//! normal level is raised by one constant gain, which keeps every word's relative loudness; a
//! soft limiter rounds off the few peaks the gain would push past full scale, so a boosted clip
//! never clips. Clips at a normal or loud level are left exactly as recorded.

/// 20 ms of 16 kHz audio: short enough to separate words from pauses, long enough to hold a
/// voiced sound.
const FRAME: usize = 320;
/// Share of the loudest frames whose energy is the speech level; a dictation is mostly speech
/// with short pauses, and the loudest quarter is speech even in a clip that is half silence.
const SPEECH_SHARE: f64 = 0.25;
/// Share of the quietest frames whose energy is the noise floor.
const FLOOR_SHARE: f64 = 0.10;
/// Where a boosted clip's speech level lands: a normal voice close to a laptop microphone.
const TARGET_DBFS: f32 = -20.0;
/// Speech at or above this is a normal level and keeps its exact samples.
const BOOST_BELOW_DBFS: f32 = -30.0;
/// The most gain ever applied; beyond it the clip is mostly microphone hiss.
const MAX_GAIN_DB: f32 = 30.0;
/// Speech must stand this far over the noise floor to be boosted, so a recording of room noise
/// alone is never turned into loud hiss.
const MIN_SPEECH_OVER_FLOOR_DB: f32 = 10.0;
/// The gain never lifts the clip's highest peak more than this over full scale, so the limiter
/// only ever rounds off a few transient peaks instead of flattening speech.
const MAX_PEAK_OVER_FULL_SCALE_DB: f32 = 6.0;
/// Speech below this is reported as a microphone input level too low to rely on: the gain
/// raises it, but the microphone's own noise was raised with it. Only speech standing out of its
/// noise counts, so a recording of room noise alone never reports a quiet microphone.
const TOO_QUIET_BELOW_DBFS: f32 = -38.0;
/// The limiter leaves samples up to this amplitude (-6 dBFS) untouched…
const LIMIT_KNEE: f32 = 0.5;
/// …and bends louder ones smoothly towards this ceiling (-0.26 dBFS), which they never pass.
const LIMIT_CEILING: f32 = 0.97;
/// The level reported for digital silence.
const SILENCE_DBFS: f32 = -120.0;
const FULL_SCALE: f32 = 32_768.0;

/// What the level check measured on a clip and the gain it applied.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LevelFix {
    /// Speech level as recorded: RMS of the loudest quarter of 20 ms frames, in dBFS.
    pub speech_dbfs: f32,
    /// Noise floor as recorded: RMS of the quietest tenth of 20 ms frames, in dBFS.
    pub floor_dbfs: f32,
    /// Highest sample as recorded, in dBFS.
    pub peak_dbfs: f32,
    /// Gain applied to the whole clip; 0 when it was left as recorded.
    pub gain_db: f32,
    /// Speech stood out of the noise but came in too low to rely on; the user should raise the
    /// input volume or move closer to the microphone.
    pub too_quiet: bool,
}

/// Measures `samples` (16 kHz mono PCM16) and, when its speech is quiet, raises the whole clip in
/// place to a normal level without clipping.
pub fn fix_level(samples: &mut [i16]) -> LevelFix {
    let (speech_dbfs, floor_dbfs, peak_dbfs) = measure(samples);
    let gain_db = gain_db(speech_dbfs, floor_dbfs, peak_dbfs);
    if gain_db > 0.0 {
        apply_gain(samples, 10f32.powf(gain_db / 20.0));
    }
    LevelFix {
        speech_dbfs,
        floor_dbfs,
        peak_dbfs,
        gain_db,
        too_quiet: speech_dbfs < TOO_QUIET_BELOW_DBFS
            && speech_dbfs - floor_dbfs >= MIN_SPEECH_OVER_FLOOR_DB,
    }
}

/// Speech level, noise floor and peak of a clip, in dBFS.
fn measure(samples: &[i16]) -> (f32, f32, f32) {
    let mut energies: Vec<f64> = samples.chunks(FRAME).map(mean_square).collect();
    energies.sort_unstable_by(f64::total_cmp);
    let speech = loudest_mean(&energies, SPEECH_SHARE);
    let floor = quietest_mean(&energies, FLOOR_SHARE);
    let peak = samples
        .iter()
        .map(|sample| i32::from(*sample).unsigned_abs())
        .max()
        .unwrap_or(0);
    (
        power_dbfs(speech),
        power_dbfs(floor),
        amplitude_dbfs(peak as f32),
    )
}

fn mean_square(frame: &[i16]) -> f64 {
    let sum: f64 = frame
        .iter()
        .map(|sample| {
            let value = f64::from(*sample);
            value * value
        })
        .sum();
    sum / frame.len().max(1) as f64
}

/// Mean of the highest `share` of ascending `energies`, at least one of them.
fn loudest_mean(energies: &[f64], share: f64) -> f64 {
    let count = share_of(energies.len(), share);
    mean(&energies[energies.len() - count..])
}

/// Mean of the lowest `share` of ascending `energies`, at least one of them.
fn quietest_mean(energies: &[f64], share: f64) -> f64 {
    mean(&energies[..share_of(energies.len(), share)])
}

fn share_of(len: usize, share: f64) -> usize {
    ((len as f64 * share).ceil() as usize).clamp(len.min(1), len)
}

fn mean(values: &[f64]) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    values.iter().sum::<f64>() / values.len() as f64
}

/// dBFS of a mean square in PCM16 units.
fn power_dbfs(mean_square: f64) -> f32 {
    if mean_square <= 0.0 {
        return SILENCE_DBFS;
    }
    let full_scale = f64::from(FULL_SCALE);
    ((10.0 * (mean_square / (full_scale * full_scale)).log10()) as f32).max(SILENCE_DBFS)
}

/// dBFS of an amplitude in PCM16 units.
fn amplitude_dbfs(amplitude: f32) -> f32 {
    if amplitude <= 0.0 {
        return SILENCE_DBFS;
    }
    (20.0 * (amplitude / FULL_SCALE).log10()).max(SILENCE_DBFS)
}

/// The gain that brings quiet speech to the target level, within the limits above; 0 for
/// speech at a normal level and for a clip with no speech standing out of its noise.
fn gain_db(speech_dbfs: f32, floor_dbfs: f32, peak_dbfs: f32) -> f32 {
    if speech_dbfs >= BOOST_BELOW_DBFS || speech_dbfs - floor_dbfs < MIN_SPEECH_OVER_FLOOR_DB {
        return 0.0;
    }
    (TARGET_DBFS - speech_dbfs)
        .min(MAX_GAIN_DB)
        .min(MAX_PEAK_OVER_FULL_SCALE_DB - peak_dbfs)
        .max(0.0)
}

fn apply_gain(samples: &mut [i16], gain: f32) {
    for sample in samples {
        let limited = limit(f32::from(*sample) / FULL_SCALE * gain);
        *sample = (limited * FULL_SCALE)
            .round()
            .clamp(f32::from(i16::MIN), f32::from(i16::MAX)) as i16;
    }
}

/// A soft limiter: identity up to the knee, then a tanh curve with the same slope at the knee
/// that approaches the ceiling and never passes it.
fn limit(value: f32) -> f32 {
    let magnitude = value.abs();
    if magnitude <= LIMIT_KNEE {
        return value;
    }
    let room = LIMIT_CEILING - LIMIT_KNEE;
    let bent = LIMIT_KNEE + room * ((magnitude - LIMIT_KNEE) / room).tanh();
    bent.copysign(value)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `samples` of a 200 Hz tone at `amplitude` (0..1 of full scale).
    fn tone(amplitude: f32, samples: usize) -> Vec<i16> {
        (0..samples)
            .map(|index| {
                let phase = index as f32 * 200.0 * std::f32::consts::TAU / 16_000.0;
                (phase.sin() * amplitude * FULL_SCALE).round() as i16
            })
            .collect()
    }

    /// A dictation stand-in: four half-second tone bursts at `speech` amplitude, each followed by
    /// a quarter-second pause holding a `floor` amplitude tone in place of microphone hiss.
    fn dictation(speech: f32, floor: f32) -> Vec<i16> {
        let mut clip = Vec::new();
        for _ in 0..4 {
            clip.extend(tone(speech, 8_000));
            clip.extend(tone(floor, 4_000));
        }
        clip
    }

    #[test]
    fn a_normal_clip_keeps_its_exact_samples() {
        let original = dictation(0.15, 0.001);
        let mut clip = original.clone();
        let fix = fix_level(&mut clip);
        assert_eq!(fix.gain_db, 0.0);
        assert!(!fix.too_quiet, "{fix:?}");
        assert_eq!(clip, original);
    }

    #[test]
    fn a_loud_clip_keeps_its_exact_samples() {
        let original = dictation(0.99, 0.002);
        let mut clip = original.clone();
        let fix = fix_level(&mut clip);
        assert_eq!(fix.gain_db, 0.0);
        assert_eq!(clip, original);
    }

    #[test]
    fn quiet_speech_is_raised_to_a_normal_level() {
        // A sine's RMS is 3 dB under its amplitude: 0.005 is about -49 dBFS of speech.
        let mut clip = dictation(0.005, 0.0002);
        let fix = fix_level(&mut clip);
        assert!((fix.speech_dbfs + 49.0).abs() < 0.5, "{fix:?}");
        assert!((fix.gain_db - 29.0).abs() < 0.5, "{fix:?}");
        assert!(fix.too_quiet, "{fix:?}");
        let (speech, _, _) = measure(&clip);
        assert!((speech - TARGET_DBFS).abs() < 0.5, "{speech}");
    }

    #[test]
    fn a_boosted_clip_never_clips() {
        // Quiet speech with one loud click: the gain is held back by the click's peak and the
        // limiter rounds the click off below full scale.
        let mut clip = dictation(0.01, 0.0003);
        clip[100] = 6_000;
        clip[101] = -6_000;
        let fix = fix_level(&mut clip);
        assert!(fix.gain_db > 0.0, "{fix:?}");
        let ceiling = (LIMIT_CEILING * FULL_SCALE) as i16;
        assert!(clip
            .iter()
            .all(|sample| sample.unsigned_abs() <= ceiling.unsigned_abs()));
        assert!(clip[100] > 20_000, "{}", clip[100]);
        assert!(clip[101] < -20_000, "{}", clip[101]);
    }

    #[test]
    fn noise_without_speech_is_neither_amplified_nor_called_quiet() {
        let original = tone(0.001, 16_000);
        let mut clip = original.clone();
        let fix = fix_level(&mut clip);
        assert_eq!(fix.gain_db, 0.0);
        assert!(!fix.too_quiet, "{fix:?}");
        assert_eq!(clip, original);
    }

    #[test]
    fn the_gain_is_capped() {
        let mut clip = dictation(0.0008, 0.000_01);
        let fix = fix_level(&mut clip);
        assert_eq!(fix.gain_db, MAX_GAIN_DB);
        assert!(fix.too_quiet);
    }

    #[test]
    fn empty_and_silent_clips_are_left_alone() {
        let mut empty: Vec<i16> = Vec::new();
        let fix = fix_level(&mut empty);
        assert_eq!(fix.gain_db, 0.0);
        assert_eq!(fix.speech_dbfs, SILENCE_DBFS);
        let mut silent = vec![0i16; 16_000];
        let fix = fix_level(&mut silent);
        assert_eq!(fix.gain_db, 0.0);
        assert!(silent.iter().all(|sample| *sample == 0));
    }

    #[test]
    fn the_limiter_is_continuous_and_bounded() {
        assert_eq!(limit(0.3), 0.3);
        assert_eq!(limit(-LIMIT_KNEE), -LIMIT_KNEE);
        assert!((limit(LIMIT_KNEE + 1e-4) - (LIMIT_KNEE + 1e-4)).abs() < 1e-5);
        assert!(limit(8.0) <= LIMIT_CEILING);
        assert!(limit(-8.0) >= -LIMIT_CEILING);
        assert!(limit(0.8) < limit(0.9));
    }
}
