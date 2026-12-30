// FilePath: src-tauri/src/features/dictation/transcription.rs
//! Speech to text for dictations, their retries and edit instructions: the engine helper's
//! on-device models (or Smart Select choosing among them), or Groq Whisper when the user chose
//! it, with the on-device choice as its fallback; the personal dictionary that primes them; and
//! the session WAV files the helper reads.

use std::path::{Path, PathBuf};
use std::time::Instant;

use sv_domain::languages::{model_languages, rerun_language};
use sv_domain::models::{
    detects_language, takes_dictionary, GROQ_WHISPER, SMART_SELECT, WHISPER_HINGLISH, WHISPER_TURBO,
};
use sv_domain::{
    AppError, AppResult, RetryReason, Settings, TranscriptQuality, TranscriptionProvider,
};
use sv_engine::{EngineTranscript, TranscribeOptions};
use sv_text::Vocabulary;

use super::elapsed_ms;
use crate::features::history::remove_audio;
use crate::features::models::smart_select;
use crate::features::models::{engine_language, is_ready};
use crate::features::{groq, health};
use crate::state::{now_ms, AppState};

pub(super) struct Heard {
    pub(super) text: String,
    pub(super) language: Option<String>,
    /// Time the model that produced `text` took, excluding recording and file writes.
    pub(super) ms: i64,
    /// The model that produced `text`.
    pub(super) model: String,
    /// The model Smart Select tried first when it ran a second one; `None` otherwise.
    pub(super) first_model: Option<String>,
    pub(super) retry_reason: Option<RetryReason>,
    /// Dictionary names the model's booster wrote in from the audio (Parakeet TDT).
    pub(super) dictionary_fixes: u32,
}

/// A transcription that produced no text: why, and which models it tried (for history).
pub(super) struct Unheard {
    pub(super) error: AppError,
    /// The last model tried; the configured choice when none ran.
    pub(super) model: String,
    pub(super) first_model: Option<String>,
    pub(super) retry_reason: Option<RetryReason>,
}

impl Unheard {
    /// Failed before any model ran.
    fn untried(settings: &Settings, error: AppError) -> Self {
        let model = match settings.transcription_provider {
            TranscriptionProvider::Groq => GROQ_WHISPER,
            TranscriptionProvider::Local => settings.transcription_model.as_str(),
        };
        Self::from_model(model, error)
    }

    fn from_model(model: &str, error: AppError) -> Self {
        Self {
            error,
            model: model.to_owned(),
            first_model: None,
            retry_reason: None,
        }
    }
}

/// The audio a transcription reads: always the WAV bytes, plus the file the helper reads once
/// it is written (retries read the kept file).
pub(super) struct Audio {
    pub(super) wav: Vec<u8>,
    pub(super) path: Option<PathBuf>,
}

/// One model's result.
struct Run {
    text: String,
    language: Option<String>,
    quality: TranscriptQuality,
    ms: i64,
    dictionary_fixes: u32,
}

impl Run {
    /// The transcript the rest of the dictation sees. Every model's result leaves the
    /// transcription stage here, so a phrase the model looped on is kept once from this point on.
    fn heard(self, model: &str, first_model: Option<&str>, reason: Option<RetryReason>) -> Heard {
        Heard {
            text: sv_text::collapse_repeats(&self.text),
            language: self.language,
            ms: self.ms,
            model: model.to_owned(),
            first_model: first_model.map(str::to_owned),
            retry_reason: reason,
            dictionary_fixes: self.dictionary_fixes,
        }
    }
}

pub(super) async fn vocabulary(state: &AppState, settings: &Settings) -> Vocabulary {
    let entries = match state.db() {
        Ok(db) => db.dictionary().await.unwrap_or_else(|error| {
            tracing::warn!(%error, "could not read the dictionary");
            Vec::new()
        }),
        Err(_) => Vec::new(),
    };
    Vocabulary::new(&entries, &settings.vocabulary_packs)
}

/// The helper reads a file, so a fresh recording is written to its own per-session WAV
/// (overlapping sessions never share one).
pub(super) async fn transcribe_fresh(
    state: &AppState,
    settings: &Settings,
    vocabulary: &Vocabulary,
    id: u64,
    audio: &mut Audio,
) -> Result<Heard, Unheard> {
    let path = write_session_wav(&audio.wav, id)
        .await
        .map_err(|error| Unheard::untried(settings, error))?;
    audio.path = Some(path);
    transcribe(state, settings, vocabulary, audio).await
}

pub(super) async fn transcribe(
    state: &AppState,
    settings: &Settings,
    vocabulary: &Vocabulary,
    audio: &Audio,
) -> Result<Heard, Unheard> {
    if settings.transcription_provider == TranscriptionProvider::Groq {
        return groq_transcribe(state, settings, vocabulary, audio).await;
    }
    let model = settings.transcription_model.as_str();
    if model == SMART_SELECT {
        return smart_transcribe(state, settings, vocabulary, audio).await;
    }
    match run(state, settings, vocabulary, audio, model).await {
        Ok(result) => {
            tracing::info!(model, words = word_count(&result), quality = ?result.quality,
                "transcribed");
            Ok(result.heard(model, None, None))
        }
        Err(error) => {
            tracing::info!(model, %error, "transcription failed");
            Err(Unheard::from_model(model, error))
        }
    }
}

/// Groq Whisper first. An error or timeout falls back to the on-device choice (Smart Select's
/// first ready model, or the chosen model when it is ready); a result Smart Select's gate doubts
/// (low confidence, or the wrong script for Hindi or Hinglish) is redone on the Mac the same way
/// a Smart Select first result would be. History records both models and why.
async fn groq_transcribe(
    state: &AppState,
    settings: &Settings,
    vocabulary: &Vocabulary,
    audio: &Audio,
) -> Result<Heard, Unheard> {
    let first_result = run_groq(state, settings, vocabulary, audio).await;
    health::provider_outcome(state, first_result.as_ref().err());
    let reason = match &first_result {
        Ok(result) => smart_select::gate(
            &result.text,
            &result.quality,
            &settings.languages,
            settings.smart_retry,
        ),
        Err(_) => Some(RetryReason::Failed),
    };
    let second = match (reason, &first_result) {
        (Some(RetryReason::MixedScript | RetryReason::WrongScript), Ok(result)) => {
            let candidates =
                smart_select::script_retry(&result.text, &settings.languages, GROQ_WHISPER);
            first_ready(state, settings, &candidates).await
        }
        (Some(_), _) => local_fallback(state, settings).await,
        (None, _) => None,
    };
    let Some((reason, second)) = reason.zip(second) else {
        log_choice(GROQ_WHISPER, &first_result, None, None);
        return match first_result {
            Ok(result) => Ok(result.heard(GROQ_WHISPER, None, None)),
            Err(error) => Err(Unheard::from_model(GROQ_WHISPER, error)),
        };
    };
    let second_result = run(state, settings, vocabulary, audio, second).await;
    log_choice(
        GROQ_WHISPER,
        &first_result,
        Some(reason),
        Some((second, &second_result)),
    );
    settle(GROQ_WHISPER, first_result, reason, second, second_result)
}

/// The on-device model Groq falls back to: what the local settings would run now.
async fn local_fallback(state: &AppState, settings: &Settings) -> Option<&'static str> {
    let model = settings.transcription_model.as_str();
    if model == SMART_SELECT {
        return ready_route(state, settings)
            .await
            .ok()
            .map(|route| route.first);
    }
    let local = sv_domain::models::LOCAL_TRANSCRIPTION_MODELS
        .iter()
        .copied()
        .find(|&id| id == model)?;
    first_ready(state, settings, &[local]).await
}

async fn run_groq(
    state: &AppState,
    settings: &Settings,
    vocabulary: &Vocabulary,
    audio: &Audio,
) -> AppResult<Run> {
    let started = Instant::now();
    let key = groq::key(state)
        .await?
        .ok_or_else(|| AppError::invalid(groq::NO_KEY))?;
    let whisper = sv_cloud::GroqWhisper {
        key: &key,
        model: &settings.groq_whisper_model,
    };
    let transcript = sv_cloud::groq_transcribe(
        &state.http,
        &whisper,
        audio.wav.clone(),
        &sv_text::whisper_prompt(&settings.languages, vocabulary),
        &model_languages(&settings.languages),
        &rerun_language(&settings.languages),
    )
    .await?;
    Ok(Run {
        text: transcript.text,
        language: transcript.language,
        quality: transcript.quality,
        ms: elapsed_ms(started),
        // Groq Whisper takes the dictionary in its prompt; there is no audio-backed booster.
        dictionary_fixes: 0,
    })
}

/// Runs the first ready model of the route, then at most one retry: on the route's next model
/// when the first errored or was unsure, on another ready model that writes the chosen script
/// when the result came back in the wrong one (see [`settle`] for which result wins).
async fn smart_transcribe(
    state: &AppState,
    settings: &Settings,
    vocabulary: &Vocabulary,
    audio: &Audio,
) -> Result<Heard, Unheard> {
    let route = ready_route(state, settings)
        .await
        .map_err(|error| Unheard::untried(settings, error))?;
    let first = route.first;
    let first_result = run(state, settings, vocabulary, audio, first).await;
    let reason = match &first_result {
        Ok(result) => smart_select::gate(
            &result.text,
            &result.quality,
            &settings.languages,
            settings.smart_retry,
        ),
        Err(_) => Some(RetryReason::Failed),
    };
    let second = match (reason, &first_result) {
        (Some(RetryReason::MixedScript | RetryReason::WrongScript), Ok(result)) => {
            let candidates = smart_select::script_retry(&result.text, &settings.languages, first);
            first_ready(state, settings, &candidates).await
        }
        (Some(_), _) => route.retry,
        (None, _) => None,
    };
    let retry = reason.zip(second);
    let Some((reason, second)) = retry else {
        log_choice(first, &first_result, None, None);
        return match first_result {
            Ok(result) => Ok(result.heard(first, None, None)),
            Err(error) => Err(Unheard::from_model(first, error)),
        };
    };

    let second_result = run(state, settings, vocabulary, audio, second).await;
    log_choice(
        first,
        &first_result,
        Some(reason),
        Some((second, &second_result)),
    );
    settle(first, first_result, reason, second, second_result)
}

/// Picks what a dictation that ran a retry keeps. A retry with text replaces the first result;
/// otherwise a successful first result stands; when both fail the retry's error is reported.
/// Either way history records both models and why the retry ran.
fn settle(
    first: &str,
    first_result: AppResult<Run>,
    reason: RetryReason,
    second: &str,
    second_result: AppResult<Run>,
) -> Result<Heard, Unheard> {
    match (second_result, first_result) {
        (Ok(retried), _) if !retried.text.trim().is_empty() => {
            Ok(retried.heard(second, Some(first), Some(reason)))
        }
        (_, Ok(kept)) => Ok(kept.heard(first, Some(first), Some(reason))),
        // The first model failed and the retry heard nothing, so nothing was said.
        (Ok(silent), Err(_)) => Ok(silent.heard(second, Some(first), Some(reason))),
        (Err(error), Err(_)) => Err(Unheard {
            error,
            model: second.to_owned(),
            first_model: Some(first.to_owned()),
            retry_reason: Some(reason),
        }),
    }
}

/// The route for the current languages, narrowed to models that can run right now.
pub(super) async fn ready_route(
    state: &AppState,
    settings: &Settings,
) -> AppResult<smart_select::ReadyRoute> {
    let route = smart_select::route(&settings.languages);
    let mut ready = Vec::with_capacity(route.len());
    for &model in &route {
        if is_ready(state, settings, model).await {
            ready.push(model);
        }
    }
    smart_select::ready_route(&settings.languages, |model| ready.contains(&model))
}

async fn first_ready(
    state: &AppState,
    settings: &Settings,
    models: &[&'static str],
) -> Option<&'static str> {
    for &model in models {
        if is_ready(state, settings, model).await {
            return Some(model);
        }
    }
    None
}

/// One line per Smart Select dictation: models, their quality numbers and why a retry ran.
/// Never the transcript.
fn log_choice(
    first: &str,
    first_result: &AppResult<Run>,
    reason: Option<RetryReason>,
    retry: Option<(&str, &AppResult<Run>)>,
) {
    let first_quality = first_result.as_ref().ok().map(|result| result.quality);
    let first_error = first_result.as_ref().err().map(ToString::to_string);
    let retry_model = retry.map(|(model, _)| model);
    let retry_quality = retry.and_then(|(_, result)| result.as_ref().ok().map(|r| r.quality));
    let retry_error = retry.and_then(|(_, result)| result.as_ref().err().map(ToString::to_string));
    tracing::info!(
        first,
        first_quality = ?first_quality,
        first_words = first_result.as_ref().ok().map(word_count),
        first_error,
        retry_reason = reason.map(RetryReason::as_str),
        retry_model,
        retry_quality = ?retry_quality,
        retry_error,
        "smart select"
    );
}

fn word_count(result: &Run) -> usize {
    sv_domain::text_stats::word_count(&result.text)
}

async fn run(
    state: &AppState,
    settings: &Settings,
    vocabulary: &Vocabulary,
    audio: &Audio,
    model: &str,
) -> AppResult<Run> {
    let started = Instant::now();
    let path = audio
        .path
        .as_deref()
        .ok_or_else(|| AppError::other("Audio file missing"))?;
    let transcribed = engine_transcribe(state, settings, vocabulary, path, model).await;
    health::model_outcome(state, model, transcribed.as_ref().err());
    let transcript = transcribed?;
    Ok(Run {
        text: transcript.text,
        language: transcript.language,
        quality: transcript.quality,
        ms: elapsed_ms(started),
        dictionary_fixes: transcript.dictionary_fixes,
    })
}

/// `path` on `model` through the helper, with the options every dictation pass gives it.
pub(super) async fn engine_transcribe(
    state: &AppState,
    settings: &Settings,
    vocabulary: &Vocabulary,
    path: &Path,
    model: &str,
) -> AppResult<EngineTranscript> {
    // Models know only spoken languages: script variants go as their base.
    let languages = model_languages(&settings.languages);
    // Whisper and TinyASR detect among the allowed languages. Whisper is primed with the
    // dictionary; Parakeet TDT's audio-backed booster and TinyASR's decoder take its names.
    let whisper = model == WHISPER_TURBO || model == WHISPER_HINGLISH;
    let prompt = if whisper {
        sv_text::whisper_prompt(&settings.languages, vocabulary)
    } else {
        String::new()
    };
    let boost = if takes_dictionary(model) {
        vocabulary.boost_terms()
    } else {
        Vec::new()
    };
    let options = TranscribeOptions {
        language: engine_language(settings, model),
        languages: if detects_language(model) {
            &languages
        } else {
            &[]
        },
        prompt: &prompt,
        vocabulary: &boost,
        timestamps: false,
    };
    state.engine.transcribe(model, path, options).await
}

async fn write_session_wav(wav: &[u8], id: u64) -> AppResult<PathBuf> {
    let path = sv_storage::paths::audio_dir()?.join(format!("session-{id}-{}.wav", now_ms()));
    tokio::fs::write(&path, wav).await.map_err(AppError::io)?;
    Ok(path)
}

/// Makes sure a failed session's audio is on disk for retry and returns its path.
pub(super) async fn keep_audio(audio: &Audio, id: u64) -> Option<PathBuf> {
    if let Some(path) = &audio.path {
        return Some(path.clone());
    }
    match write_session_wav(&audio.wav, id).await {
        Ok(path) => Some(path),
        Err(error) => {
            tracing::error!(%error, "could not keep the audio of a failed dictation");
            None
        }
    }
}

pub(super) async fn discard_audio(audio: &Audio) {
    if let Some(path) = &audio.path {
        remove_audio(path).await;
    }
}

#[cfg(test)]
mod tests {
    use sv_domain::models::{INDIC_HINGLISH, PARAKEET_TDT_V2, PARAKEET_TDT_V3, WHISPER_HINGLISH};

    use super::*;

    fn heard(text: &str) -> AppResult<Run> {
        Ok(Run {
            text: text.to_owned(),
            language: Some("en".to_owned()),
            quality: TranscriptQuality::default(),
            ms: 100,
            dictionary_fixes: 0,
        })
    }

    fn failed(message: &str) -> AppResult<Run> {
        Err(AppError::network(message))
    }

    fn route_of(result: &Result<Heard, Unheard>) -> (&str, Option<&str>, Option<RetryReason>) {
        match result {
            Ok(heard) => (
                &heard.model,
                heard.first_model.as_deref(),
                heard.retry_reason,
            ),
            Err(unheard) => (
                &unheard.model,
                unheard.first_model.as_deref(),
                unheard.retry_reason,
            ),
        }
    }

    #[test]
    fn a_retry_with_text_replaces_the_first_result() {
        let low = RetryReason::LowConfidence;
        let settled = settle(
            WHISPER_HINGLISH,
            heard("kal"),
            low,
            PARAKEET_TDT_V2,
            heard("call"),
        );
        assert_eq!(
            route_of(&settled),
            (PARAKEET_TDT_V2, Some(WHISPER_HINGLISH), Some(low))
        );
        assert_eq!(
            settled.ok().map(|heard| heard.text).as_deref(),
            Some("call")
        );

        let offline = RetryReason::Failed;
        let settled = settle(
            PARAKEET_TDT_V3,
            failed("model failed to load"),
            offline,
            WHISPER_HINGLISH,
            heard("hi"),
        );
        assert_eq!(
            route_of(&settled),
            (WHISPER_HINGLISH, Some(PARAKEET_TDT_V3), Some(offline))
        );
    }

    #[test]
    fn a_failed_or_empty_retry_keeps_a_successful_first_result() {
        let low = RetryReason::LowConfidence;
        for retry in [failed("timeout"), heard("  ")] {
            let settled = settle(
                WHISPER_HINGLISH,
                heard("kal milte"),
                low,
                PARAKEET_TDT_V2,
                retry,
            );
            assert_eq!(
                route_of(&settled),
                (WHISPER_HINGLISH, Some(WHISPER_HINGLISH), Some(low))
            );
            assert_eq!(
                settled.ok().map(|heard| heard.text).as_deref(),
                Some("kal milte")
            );
        }
    }

    #[test]
    fn when_both_fail_the_retry_error_is_reported_against_the_last_model() {
        let settled = settle(
            PARAKEET_TDT_V3,
            failed("model failed to load"),
            RetryReason::Failed,
            WHISPER_HINGLISH,
            failed("model missing"),
        );
        assert_eq!(
            route_of(&settled),
            (
                WHISPER_HINGLISH,
                Some(PARAKEET_TDT_V3),
                Some(RetryReason::Failed)
            )
        );
        let error = settled.err().map(|unheard| unheard.error);
        assert_eq!(error, Some(AppError::network("model missing")));
    }

    #[test]
    fn a_silent_retry_after_a_failure_is_no_speech() {
        let settled = settle(
            PARAKEET_TDT_V3,
            failed("model failed to load"),
            RetryReason::Failed,
            WHISPER_HINGLISH,
            heard(""),
        );
        assert_eq!(settled.ok().map(|heard| heard.text).as_deref(), Some(""));
    }

    #[test]
    fn a_failed_groq_request_falls_back_to_the_local_model_and_history_says_so() {
        let settled = settle(
            GROQ_WHISPER,
            failed("Groq did not answer within 12 s"),
            RetryReason::Failed,
            PARAKEET_TDT_V3,
            heard("Ajjwar Hitanshu Nishant"),
        );
        assert_eq!(
            route_of(&settled),
            (
                PARAKEET_TDT_V3,
                Some(GROQ_WHISPER),
                Some(RetryReason::Failed)
            )
        );
        assert_eq!(
            settled.ok().map(|heard| heard.text).as_deref(),
            Some("Ajjwar Hitanshu Nishant")
        );
    }

    #[test]
    fn a_dictation_that_never_reached_a_model_names_the_chosen_provider() {
        let mut settings = Settings {
            transcription_model: PARAKEET_TDT_V3.to_owned(),
            ..Settings::default()
        };
        let local = Unheard::untried(&settings, AppError::other("disk full"));
        assert_eq!(local.model, PARAKEET_TDT_V3);
        settings.transcription_provider = TranscriptionProvider::Groq;
        let groq = Unheard::untried(&settings, AppError::other("disk full"));
        assert_eq!(groq.model, GROQ_WHISPER);
    }

    #[test]
    fn a_runaway_repeated_phrase_leaves_transcription_once() {
        // A dictation the Hinglish model looped on (T8183): one phrase 19 times, then the
        // window seam and the speech after it.
        let looped = "aaj kal ke baad mein ".repeat(19);
        let transcript = format!(
            "Next is question seven eighty five Jaise ki hai {looped}aaj kal kal ke I think it is fine"
        );
        let run = heard(&transcript).expect("a transcript");
        assert_eq!(
            run.heard(INDIC_HINGLISH, None, None).text,
            "Next is question seven eighty five Jaise ki hai aaj kal ke baad mein aaj kal kal ke \
             I think it is fine"
        );
    }
}
