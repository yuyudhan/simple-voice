// FilePath: crates/sv-mobile/src/pieces.rs
//! A recording on its way to a provider that takes only so much sound at once: cut where nobody
//! speaks, sent piece by piece, and joined in order. Also closes the WAV of a recording the app
//! never got to finish.

use std::future::Future;
use std::io::SeekFrom;
use std::path::Path;
use std::time::Duration;

use bytes::Bytes;
use sv_domain::{AppError, AppResult, ProviderFault};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};

/// A 16 kHz mono PCM16 WAV: a 44-byte header, then the samples.
pub(crate) const HEADER_BYTES: usize = 44;
const SAMPLE_RATE: u32 = 16_000;
const BYTES_PER_SECOND: usize = 32_000;
/// About 7.7 MB: well under Groq's 25 MB, and short enough to upload on a slow connection.
const PIECE_BYTES: usize = 240 * BYTES_PER_SECOND;
/// How far back from a piece's end the quietest moment is looked for.
const SEARCH_BYTES: usize = 30 * BYTES_PER_SECOND;
/// The quiet a cut needs around it (0.3 s), and the steps it is looked for in (20 ms).
const QUIET_STEPS: usize = 15;
const STEP_BYTES: usize = BYTES_PER_SECOND / 50;
/// A piece that failed on the way is sent once more after this long.
const RETRY_AFTER: Duration = Duration::from_secs(2);

/// Runs `hear` on each piece in order, each a WAV of its own, and returns what it heard.
pub(crate) async fn hear_in_pieces<T, F>(
    path: &Path,
    hear: impl Fn(Bytes) -> F,
) -> AppResult<Vec<T>>
where
    F: Future<Output = AppResult<T>>,
{
    let mut file = tokio::fs::File::open(path).await?;
    let mut left = sound_bytes(file.metadata().await?.len());
    file.seek(SeekFrom::Start(HEADER_BYTES as u64)).await?;
    let mut heard = Vec::new();
    while left > 0 {
        let whole = left <= PIECE_BYTES + SEARCH_BYTES;
        let take = if whole { left } else { PIECE_BYTES };
        let mut wav = Vec::with_capacity(HEADER_BYTES + take);
        wav.extend_from_slice(&header(take));
        wav.resize(HEADER_BYTES + take, 0);
        file.read_exact(&mut wav[HEADER_BYTES..]).await?;
        if !whole {
            let cut = quietest(&wav[HEADER_BYTES..]);
            wav.truncate(HEADER_BYTES + cut);
            wav[..HEADER_BYTES].copy_from_slice(&header(cut));
            let back = i64::try_from(take - cut).map_err(AppError::other)?;
            file.seek(SeekFrom::Current(-back)).await?;
        }
        left -= wav.len() - HEADER_BYTES;
        heard.push(hear_again(wav.into(), &hear).await?);
    }
    Ok(heard)
}

/// One lost request must not cost a long dictation.
async fn hear_again<T, F>(wav: Bytes, hear: &impl Fn(Bytes) -> F) -> AppResult<T>
where
    F: Future<Output = AppResult<T>>,
{
    match hear(wav.clone()).await {
        Err(error) if is_passing(&error) => {
            tracing::warn!(%error, "a piece of the recording was not heard; sending it again");
            tokio::time::sleep(RETRY_AFTER).await;
            hear(wav).await
        }
        heard => heard,
    }
}

/// Whether the failure is the connection's or the provider's moment, not the key's or the sound's.
pub(crate) fn is_passing(error: &AppError) -> bool {
    match error {
        AppError::Network(_) => true,
        AppError::Provider { fault, .. } => *fault != ProviderFault::Unauthorized,
        _ => false,
    }
}

/// The middle of the quietest 0.3 s near the end of `sound`; of equally quiet ones, the last.
fn quietest(sound: &[u8]) -> usize {
    let from = sound.len().saturating_sub(SEARCH_BYTES);
    let steps: Vec<f64> = sound[from..]
        .chunks_exact(STEP_BYTES)
        .map(|step| {
            step.chunks_exact(2)
                .map(|pair| f64::from(i16::from_le_bytes([pair[0], pair[1]])).powi(2))
                .sum()
        })
        .collect();
    steps
        .windows(QUIET_STEPS)
        .map(|window| window.iter().sum::<f64>())
        .enumerate()
        .min_by(|(at, one), (other_at, other)| one.total_cmp(other).then(other_at.cmp(at)))
        .map_or(sound.len(), |(at, _)| {
            from + (at + QUIET_STEPS / 2) * STEP_BYTES
        })
}

/// Writes the lengths into the header of a recording that was cut off, and returns how long it is
/// in milliseconds.
pub(crate) async fn close_recording(path: &Path) -> AppResult<i64> {
    let mut file = tokio::fs::OpenOptions::new().write(true).open(path).await?;
    let sound = sound_bytes(file.metadata().await?.len());
    file.write_all(&header(sound)).await?;
    file.flush().await?;
    i64::try_from(sound * 1000 / BYTES_PER_SECOND).map_err(AppError::other)
}

/// The whole samples in a WAV file of `file_bytes`.
fn sound_bytes(file_bytes: u64) -> usize {
    usize::try_from(file_bytes)
        .unwrap_or(usize::MAX)
        .saturating_sub(HEADER_BYTES)
        / 2
        * 2
}

fn header(sound: usize) -> [u8; HEADER_BYTES] {
    let sound = u32::try_from(sound).unwrap_or(u32::MAX - 36);
    let mut header = [0; HEADER_BYTES];
    let fields: [&[u8]; 13] = [
        b"RIFF",
        &(sound + 36).to_le_bytes(),
        b"WAVE",
        b"fmt ",
        &16_u32.to_le_bytes(),
        &1_u16.to_le_bytes(),
        &1_u16.to_le_bytes(),
        &SAMPLE_RATE.to_le_bytes(),
        &(SAMPLE_RATE * 2).to_le_bytes(),
        &2_u16.to_le_bytes(),
        &16_u16.to_le_bytes(),
        b"data",
        &sound.to_le_bytes(),
    ];
    let mut at = 0;
    for field in fields {
        header[at..at + field.len()].copy_from_slice(field);
        at += field.len();
    }
    header
}

#[cfg(test)]
mod tests {
    use std::cell::{Cell, RefCell};

    use super::*;

    /// Each "word" is 0.5 s of its own loudness, then a breath of 0.35 s. That beat does not fit a
    /// whole number of times into a piece, so a cut at a fixed place goes through a word.
    fn speech(words: impl Iterator<Item = i16>, pause_every: usize) -> Vec<u8> {
        let mut wav = header(0).to_vec();
        for (count, word) in words.enumerate() {
            wav.extend(
                [word, -word]
                    .repeat(4_000)
                    .iter()
                    .flat_map(|sample| sample.to_le_bytes()),
            );
            let pause = match (count + 1) % pause_every {
                0 => [2, 10, 30][count / pause_every % 3] * BYTES_PER_SECOND,
                _ => BYTES_PER_SECOND * 7 / 20,
            };
            wav.extend(std::iter::repeat_n(0, pause));
        }
        wav
    }

    /// The words in a piece, as [`speech`] wrote them; a cut word shows as a short one.
    fn words(wav: &[u8]) -> Vec<(i16, usize)> {
        let mut words: Vec<(i16, usize)> = Vec::new();
        let mut quiet = true;
        for pair in wav[HEADER_BYTES..].chunks_exact(2) {
            let sample = i16::from_le_bytes([pair[0], pair[1]]).abs();
            match words.last_mut() {
                _ if sample == 0 => {}
                Some(word) if !quiet => word.1 += 1,
                _ => words.push((sample, 1)),
            }
            quiet = sample == 0;
        }
        words
    }

    fn length_in_header(wav: &[u8]) -> usize {
        u32::from_le_bytes([wav[40], wav[41], wav[42], wav[43]]) as usize
    }

    #[tokio::test]
    async fn every_word_of_a_long_recording_is_heard_once_and_in_order() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("long.wav");
        let said: Vec<i16> = (1..=900).collect();
        let sound = speech(said.iter().copied(), 40);
        assert!(
            sound.len() > 25 * 1024 * 1024,
            "more than one upload may carry"
        );
        std::fs::write(&path, sound).unwrap();

        let pieces = hear_in_pieces(&path, |wav| async move {
            assert!(wav.len() <= HEADER_BYTES + PIECE_BYTES + SEARCH_BYTES);
            assert_eq!(length_in_header(&wav), wav.len() - HEADER_BYTES);
            Ok(words(&wav))
        })
        .await
        .unwrap();

        assert!(pieces.len() > 3);
        let heard: Vec<_> = pieces.into_iter().flatten().collect();
        let expected: Vec<_> = said.into_iter().map(|word| (word, 8_000)).collect();
        assert_eq!(heard, expected);
    }

    #[tokio::test]
    async fn a_piece_lost_on_the_way_is_sent_again_and_a_refused_key_is_not() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("short.wav");
        std::fs::write(&path, speech(1..=3, 40)).unwrap();

        let sent = RefCell::new(Vec::new());
        let heard = hear_in_pieces(&path, |wav| {
            sent.borrow_mut().push(wav.len());
            let first = sent.borrow().len() == 1;
            async move {
                if first {
                    Err(AppError::network("lost"))
                } else {
                    Ok(words(&wav).len())
                }
            }
        })
        .await;
        assert_eq!(heard, Ok(vec![3]));
        assert_eq!(sent.borrow().len(), 2);

        let tries = Cell::new(0);
        let refused = hear_in_pieces(&path, |_| {
            tries.set(tries.get() + 1);
            async {
                Err::<(), _>(AppError::Provider {
                    fault: ProviderFault::Unauthorized,
                    message: "bad key".to_owned(),
                })
            }
        })
        .await;
        assert!(refused.is_err());
        assert_eq!(tries.get(), 1);
    }

    #[tokio::test]
    async fn a_recording_cut_off_by_the_app_closing_gets_its_length_back() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("cut.wav");
        let mut sound = speech(1..=5, 40);
        let whole = sound.len() - HEADER_BYTES;
        sound.push(7);
        std::fs::write(&path, sound).unwrap();
        assert_eq!(close_recording(&path).await.unwrap(), 4_250);
        assert_eq!(length_in_header(&std::fs::read(&path).unwrap()), whole);
    }
}
