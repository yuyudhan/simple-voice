// FilePath: crates/sv-mobile/src/pipeline.rs
//! One finished phone recording → text for the keyboard and a history row. The same steps as
//! the desktop pipeline minus pasting: the chosen voice (Groq Whisper or a model on the phone),
//! the deterministic rules, then for Groq dictations the Groq formatting pass (the only
//! formatter a phone has; `postProcessing = "off"` turns it off). A failed transcription keeps
//! its audio so it can be retried (D-14).

use std::path::{Path, PathBuf};
use std::time::Instant;

use serde::Serialize;
use sv_cloud::{GroqChat, GroqWhisper};
use sv_domain::catalog::engine_language;
use sv_domain::models::{groq_llm_id, GROQ_WHISPER, TINY_ASR};
use sv_domain::{
    AppError, AppResult, HistoryEntry, HistoryStatus, NewHistory, PostProcessing, Settings, Style,
};
use sv_storage::secrets::GROQ_API_KEY;
use sv_storage::Db;
use sv_text::{PolishOutcome, PolishTarget, Vocabulary};

use crate::voice::{choose, PhoneRequest, PhoneSpeech, Voice, NO_GROQ_KEY};

/// Formatting only shortens a transcript, so its reply fits comfortably.
const POLISH_MAX_TOKENS: u32 = 2048;
/// The smallest WAV file that holds any audio: a 44-byte header plus samples.
const WAV_HEADER_BYTES: usize = 44;
const EMPTY_RECORDING: &str = "The recording is empty";

/// A recording the keyboard finished and wrote to `wav_path` (16 kHz mono PCM16 WAV).
#[derive(Debug, Clone)]
pub struct Recording {
    pub wav_path: PathBuf,
    pub duration_ms: i64,
    pub app_name: Option<String>,
    /// The Android package (or iOS bundle id) of the app being typed in.
    pub app_id: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Dictation {
    /// Text for the cursor, ending in whitespace so dictations never run together (D-16).
    /// `id` is its history row, for [`Db::mark_history_not_pasted`] if it never lands.
    #[serde(rename_all = "camelCase")]
    Text {
        id: i64,
        text: String,
        unformatted: bool,
    },
    /// Nothing was said; nothing is kept.
    NoSpeech,
    /// Transcription failed. The audio is kept and `id` (when the row was saved) can be retried.
    Failed { id: Option<i64>, message: String },
}

/// How a retried dictation reached the user, which decides its history status.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Delivery {
    /// Inserted at the cursor by the keyboard.
    Inserted,
    /// Copied to the clipboard by the app, the field it was meant for being gone.
    Copied,
}

pub(crate) struct Heard {
    pub(crate) text: String,
    pub(crate) language: Option<String>,
    pub(crate) ms: i64,
    /// Transcribed on the phone, not by Groq.
    pub(crate) on_phone: bool,
}

pub async fn dictate(
    db: &Db,
    http: &reqwest::Client,
    phone: &impl PhoneSpeech,
    recording: Recording,
) -> Dictation {
    let started = Instant::now();
    let created_at = chrono::Utc::now().timestamp_millis();
    let wav_path = recording.wav_path.to_string_lossy().into_owned();
    let settings = match db.settings().await {
        Ok(settings) => settings,
        Err(error) => return failed(None, error),
    };
    // Per-app styles reach the phone too: the keyboard knows the app it types into.
    let (style, style_source) =
        settings.style_for(recording.app_id.as_deref(), recording.app_name.as_deref());
    let mut row = NewHistory {
        created_at,
        status: HistoryStatus::Failed,
        raw_text: String::new(),
        final_text: String::new(),
        source_text: None,
        error: None,
        model: GROQ_WHISPER.to_owned(),
        format_model: None,
        language: None,
        style,
        style_source: Some(style_source),
        audio_ms: recording.duration_ms,
        latency_ms: 0,
        transcribe_ms: None,
        format_ms: None,
        dictionary_fixes: 0,
        app_name: recording.app_name,
        bundle_id: recording.app_id,
        audio_path: None,
        // Phones run the one chosen voice, so no second model ever retries a dictation.
        first_model: None,
        retry_reason: None,
    };

    let vocabulary = vocabulary(db, &settings).await;
    let voice = voice_now(db, &settings, phone).await;
    if let Ok(voice) = &voice {
        row.model = voice.model().to_owned();
    }
    let ears = Ears {
        db,
        http,
        phone,
        settings: &settings,
        vocabulary: &vocabulary,
    };
    let heard = match &voice {
        Ok(voice) => ears.hear(voice, &recording.wav_path).await,
        Err(error) => Err(error.clone()),
    };
    let heard = match heard {
        Ok(heard) if heard.text.trim().is_empty() => {
            remove_audio(&recording.wav_path).await;
            return Dictation::NoSpeech;
        }
        Ok(heard) => heard,
        Err(error) => {
            // Never lose a dictation: keep the audio and a retryable history row.
            row.error = Some(error.to_string());
            row.audio_path = Some(wav_path);
            row.latency_ms = elapsed_ms(started);
            let id = match db.insert_history(row).await {
                Ok(entry) => Some(entry.id),
                Err(db_error) => {
                    tracing::error!(%db_error, "could not save the failed dictation");
                    None
                }
            };
            return failed(id, error);
        }
    };

    let formatted = sv_text::format(&heard.text, &vocabulary, style);
    let (final_text, unformatted) = match ears.polish(&heard, style, &formatted.text).await {
        Polish::Polished(text, ms) => {
            row.format_model = Some(groq_llm_id(&settings.groq_formatting_model));
            row.format_ms = Some(ms);
            row.status = HistoryStatus::Pasted;
            (text, false)
        }
        Polish::NotRun => {
            row.status = HistoryStatus::Pasted;
            (formatted.text, false)
        }
        Polish::Unformatted(reason) => {
            row.status = HistoryStatus::Unformatted;
            row.error = Some(reason);
            (formatted.text, true)
        }
    };
    row.raw_text = heard.text;
    row.language = heard.language;
    row.transcribe_ms = Some(heard.ms);
    row.dictionary_fixes = i64::from(formatted.rule_hits);
    row.final_text = final_text.clone();
    row.latency_ms = elapsed_ms(started);
    let saved = db.insert_history(row).await;
    remove_audio(&recording.wav_path).await;
    match saved {
        Ok(entry) => Dictation::Text {
            id: entry.id,
            text: with_separator(&final_text),
            unformatted,
        },
        Err(error) => {
            // The text is still worth inserting; only the history row is missing.
            tracing::error!(%error, "could not save the dictation to history");
            Dictation::Text {
                id: 0,
                text: with_separator(&final_text),
                unformatted,
            }
        }
    }
}

/// Re-runs a failed dictation from its kept audio. The caller delivers the returned text
/// (ending in whitespace when `delivery` is [`Delivery::Inserted`]).
pub async fn retry(
    db: &Db,
    http: &reqwest::Client,
    phone: &impl PhoneSpeech,
    id: i64,
    delivery: Delivery,
) -> AppResult<(HistoryEntry, String)> {
    let entry = db
        .history_entry(id)
        .await?
        .ok_or_else(|| AppError::NotFound(format!("Dictation {id}")))?;
    let path = db
        .history_audio_path(id)
        .await?
        .ok_or_else(|| AppError::invalid("This dictation has no saved audio to retry"))?;
    let settings = db.settings().await?;
    let vocabulary = vocabulary(db, &settings).await;
    let voice = voice_now(db, &settings, phone).await?;
    let started = Instant::now();
    let mut row = NewHistory {
        created_at: entry.created_at,
        status: HistoryStatus::Failed,
        raw_text: entry.raw_text,
        final_text: entry.text,
        source_text: None,
        error: None,
        model: voice.model().to_owned(),
        format_model: None,
        language: entry.language,
        // A retry keeps the style the dictation was made with.
        style: entry.style,
        style_source: entry.style_source,
        audio_ms: entry.audio_ms,
        latency_ms: entry.latency_ms,
        transcribe_ms: None,
        format_ms: None,
        dictionary_fixes: entry.dictionary_fixes,
        app_name: entry.app_name,
        bundle_id: entry.bundle_id,
        audio_path: Some(path.clone()),
        first_model: None,
        retry_reason: None,
    };

    let ears = Ears {
        db,
        http,
        phone,
        settings: &settings,
        vocabulary: &vocabulary,
    };
    let heard = match ears.hear(&voice, Path::new(&path)).await {
        Ok(heard) if heard.text.trim().is_empty() => {
            Err(AppError::other("No speech was detected in the saved audio"))
        }
        other => other,
    };
    let heard = match heard {
        Ok(heard) => heard,
        Err(error) => {
            row.error = Some(error.to_string());
            db.update_history(id, row).await?;
            return Err(error);
        }
    };

    let formatted = sv_text::format(&heard.text, &vocabulary, entry.style);
    let final_text = match ears.polish(&heard, entry.style, &formatted.text).await {
        Polish::Polished(text, ms) => {
            row.format_model = Some(groq_llm_id(&settings.groq_formatting_model));
            row.format_ms = Some(ms);
            text
        }
        Polish::NotRun | Polish::Unformatted(_) => formatted.text,
    };
    row.status = match delivery {
        Delivery::Inserted => HistoryStatus::Pasted,
        Delivery::Copied => HistoryStatus::NotPasted,
    };
    row.raw_text = heard.text;
    row.language = heard.language;
    row.transcribe_ms = Some(heard.ms);
    row.dictionary_fixes = i64::from(formatted.rule_hits);
    row.final_text = final_text.clone();
    row.latency_ms = elapsed_ms(started);
    row.audio_path = None;
    let updated = db.update_history(id, row).await?;
    remove_audio(Path::new(&path)).await;
    let text = match delivery {
        Delivery::Inserted => with_separator(&final_text),
        Delivery::Copied => final_text,
    };
    Ok((updated, text))
}

/// The voice the settings choose now; the reason nothing can transcribe otherwise.
async fn voice_now(db: &Db, settings: &Settings, phone: &impl PhoneSpeech) -> AppResult<Voice> {
    let has_key = groq_key(db).await?.is_some();
    choose(settings, has_key, &phone.reach(settings).await)
        .map_err(|why| AppError::invalid(why.line))
}

/// What turning a recording into finished text needs.
struct Ears<'a, P> {
    db: &'a Db,
    http: &'a reqwest::Client,
    phone: &'a P,
    settings: &'a Settings,
    vocabulary: &'a Vocabulary,
}

impl<P: PhoneSpeech> Ears<'_, P> {
    async fn hear(&self, voice: &Voice, wav_path: &Path) -> AppResult<Heard> {
        let model = match voice {
            Voice::Groq => {
                let wav = read_wav(wav_path).await?;
                return transcribe(self.db, self.http, self.settings, self.vocabulary, wav).await;
            }
            Voice::Phone(model) => model,
        };
        let size = tokio::fs::metadata(wav_path).await.map_err(AppError::io)?;
        if size.len() <= WAV_HEADER_BYTES as u64 {
            return Err(AppError::invalid(EMPTY_RECORDING));
        }
        let started = Instant::now();
        let languages = sv_domain::languages::model_languages(&self.settings.languages);
        // Parakeet's dictionary booster is a second model, which phones do not download.
        let names = if model == TINY_ASR {
            self.vocabulary.boost_terms()
        } else {
            Vec::new()
        };
        let request = PhoneRequest {
            model,
            wav_path,
            language: engine_language(self.settings, model),
            languages: &languages,
            vocabulary: &names,
        };
        let transcript = self.phone.transcribe(request).await?;
        Ok(Heard {
            text: transcript.text,
            language: transcript.language,
            ms: elapsed_ms(started),
            on_phone: true,
        })
    }

    /// The Groq formatting pass, for what Groq already heard: a dictation transcribed on the
    /// phone never leaves it.
    async fn polish(&self, heard: &Heard, style: Style, text: &str) -> Polish {
        if heard.on_phone {
            return Polish::NotRun;
        }
        let terms = &self.vocabulary.terms;
        post_process(self.http, self.db, self.settings, style, terms, text).await
    }
}

enum Polish {
    Polished(String, i64),
    NotRun,
    Unformatted(String),
}

pub(crate) async fn transcribe(
    db: &Db,
    http: &reqwest::Client,
    settings: &Settings,
    vocabulary: &Vocabulary,
    wav: Vec<u8>,
) -> AppResult<Heard> {
    let key = groq_key(db)
        .await?
        .ok_or_else(|| AppError::invalid(NO_GROQ_KEY))?;
    let started = Instant::now();
    // Models know only spoken languages: script variants go as their base (as on the desktop).
    let languages = sv_domain::languages::model_languages(&settings.languages);
    let whisper = GroqWhisper {
        key: &key,
        model: &settings.groq_whisper_model,
    };
    let transcript = sv_cloud::groq_transcribe(
        http,
        &whisper,
        wav,
        &sv_text::whisper_prompt(&settings.languages, vocabulary),
        &languages,
        &settings.fallback_language,
    )
    .await?;
    Ok(Heard {
        text: transcript.text,
        language: transcript.language,
        ms: elapsed_ms(started),
        on_phone: false,
    })
}

/// The phone apps format with Groq only; the desktop's on-device formatters do not exist there,
/// so any choice but Off means Groq.
async fn post_process(
    http: &reqwest::Client,
    db: &Db,
    settings: &Settings,
    style: Style,
    terms: &[String],
    text: &str,
) -> Polish {
    if settings.post_processing == PostProcessing::Off
        || text.trim().is_empty()
        || sv_text::should_skip_polish(text).is_some()
    {
        return Polish::NotRun;
    }
    let key = match groq_key(db).await {
        Ok(Some(key)) => key,
        Ok(None) => return Polish::Unformatted("no Groq API key".to_owned()),
        Err(error) => return Polish::Unformatted(error.to_string()),
    };
    let prompt =
        sv_text::polish_prompt(text, terms, style, PolishTarget::Chat, &settings.languages);
    let chat = GroqChat {
        key: &key,
        model: &settings.groq_formatting_model,
    };
    let started = Instant::now();
    let limit = sv_text::polish_timeout(text);
    let outcome =
        match sv_cloud::chat_completion(http, &chat, &prompt, POLISH_MAX_TOKENS, limit).await {
            Ok(reply) => sv_text::accept_polish(text, &reply.text, reply.finished),
            Err(reason) => PolishOutcome::Skipped(reason),
        };
    match outcome {
        PolishOutcome::Polished(polished) => Polish::Polished(polished, elapsed_ms(started)),
        PolishOutcome::Skipped(reason) => Polish::Unformatted(reason),
    }
}

/// The saved Groq key (`sv_storage::secrets`, beside the phone's database), `None` when blank.
pub async fn groq_key(db: &Db) -> AppResult<Option<String>> {
    let secret = db.secret(GROQ_API_KEY).await;
    tokio::task::spawn_blocking(move || secret.read())
        .await
        .map_err(|error| AppError::other(format!("Reading the Groq key stopped: {error}")))?
}

/// The phone's prompt words and rules: its dictionary plus the built-in packs it chose.
pub(crate) async fn vocabulary(db: &Db, settings: &Settings) -> Vocabulary {
    let entries = db.dictionary().await.unwrap_or_else(|error| {
        tracing::warn!(%error, "could not read the dictionary");
        Vec::new()
    });
    Vocabulary::new(&entries, &settings.vocabulary_packs)
}

pub(crate) async fn read_wav(path: &Path) -> AppResult<Vec<u8>> {
    let wav = tokio::fs::read(path).await.map_err(AppError::io)?;
    if wav.len() <= WAV_HEADER_BYTES {
        return Err(AppError::invalid(EMPTY_RECORDING));
    }
    Ok(wav)
}

/// Removes a recording. A file that is already gone is the desired end state.
pub(crate) async fn remove_audio(path: &Path) {
    match tokio::fs::remove_file(path).await {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => tracing::warn!(%error, path = %path.display(), "could not delete audio"),
    }
}

fn failed(id: Option<i64>, error: AppError) -> Dictation {
    Dictation::Failed {
        id,
        message: error.to_string(),
    }
}

/// Appends a space unless the text already ends in whitespace (D-16).
pub(crate) fn with_separator(text: &str) -> String {
    if text.is_empty() || text.ends_with(char::is_whitespace) {
        return text.to_owned();
    }
    format!("{text} ")
}

pub(crate) fn elapsed_ms(since: Instant) -> i64 {
    i64::try_from(since.elapsed().as_millis()).unwrap_or(i64::MAX)
}

#[cfg(test)]
mod tests {
    use sv_domain::models::APPLE_SPEECH;

    use super::*;
    use crate::voice::{PhoneTranscript, Reach};

    /// A phone whose Apple Speech is ready and hears `says`, or fails without it.
    struct Phone {
        says: Option<&'static str>,
        reach: Reach,
    }

    impl Phone {
        fn none() -> Self {
            Self {
                says: None,
                reach: Reach {
                    online: true,
                    ..Reach::default()
                },
            }
        }

        fn saying(text: &'static str) -> Self {
            Self {
                says: Some(text),
                reach: Reach {
                    online: false,
                    offers_models: true,
                    ready_models: vec![APPLE_SPEECH.to_owned()],
                },
            }
        }
    }

    impl PhoneSpeech for Phone {
        async fn reach(&self, _: &Settings) -> Reach {
            self.reach.clone()
        }

        async fn transcribe(&self, request: PhoneRequest<'_>) -> AppResult<PhoneTranscript> {
            assert_eq!(request.model, APPLE_SPEECH);
            let text = self.says.ok_or_else(|| AppError::other("model broke"))?;
            Ok(PhoneTranscript {
                text: text.to_owned(),
                language: Some("en".to_owned()),
            })
        }
    }

    fn recording(wav_path: &Path) -> Recording {
        Recording {
            wav_path: wav_path.to_owned(),
            duration_ms: 1_000,
            app_name: None,
            app_id: None,
        }
    }

    /// A WAV header and one second of silence: enough for the pipeline to try it.
    fn write_wav(dir: &Path) -> PathBuf {
        let path = dir.join("session.wav");
        std::fs::write(&path, vec![0_u8; WAV_HEADER_BYTES + 32_000]).unwrap();
        path
    }

    async fn open_without_key() -> Option<(tempfile::TempDir, Db)> {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        // GROQ_API_KEY in the environment would reach the network; these cases need no key.
        groq_key(&db).await.unwrap().is_none().then_some((dir, db))
    }

    #[tokio::test]
    async fn a_failed_dictation_keeps_its_audio_and_a_retryable_row() {
        let Some((dir, db)) = open_without_key().await else {
            return;
        };
        let wav_path = write_wav(dir.path());
        let recording = Recording {
            wav_path: wav_path.clone(),
            duration_ms: 1_000,
            app_name: Some("Messages".to_owned()),
            app_id: Some("com.google.android.apps.messaging".to_owned()),
        };

        let outcome = dictate(&db, &http_client(), &Phone::none(), recording).await;
        let Dictation::Failed {
            id: Some(id),
            message,
        } = outcome
        else {
            panic!("expected a saved failure, got {outcome:?}");
        };
        assert_eq!(message, NO_GROQ_KEY);
        assert!(wav_path.exists(), "the audio must survive for Retry");
        let entry = db.history_entry(id).await.unwrap().unwrap();
        assert_eq!(entry.status, HistoryStatus::Failed);
        assert!(entry.can_retry);
        assert_eq!(
            entry.bundle_id.as_deref(),
            Some("com.google.android.apps.messaging")
        );

        // Retrying without a key fails the same way and leaves the row retryable.
        let retried = retry(&db, &http_client(), &Phone::none(), id, Delivery::Inserted).await;
        assert!(matches!(retried, Err(AppError::InvalidInput(_))));
        assert!(db.history_entry(id).await.unwrap().unwrap().can_retry);
        assert!(wav_path.exists());
    }

    #[tokio::test]
    async fn a_phone_model_dictates_offline_without_a_key() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        let wav_path = write_wav(dir.path());
        let phone = Phone::saying("send the notes to priya");

        let outcome = dictate(&db, &http_client(), &phone, recording(&wav_path)).await;
        let Dictation::Text {
            id,
            text,
            unformatted,
        } = outcome
        else {
            panic!("expected text, got {outcome:?}");
        };
        assert!(text.ends_with(' ') && !unformatted, "{text:?}");
        assert!(!wav_path.exists());
        let entry = db.history_entry(id).await.unwrap().unwrap();
        assert_eq!(entry.model, APPLE_SPEECH);
        assert_eq!(entry.status, HistoryStatus::Pasted);
        assert_eq!(entry.format_model_name, None);
    }

    #[tokio::test]
    async fn a_failed_phone_model_keeps_the_audio_and_retry_runs_it_again() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        let wav_path = write_wav(dir.path());
        let broken = Phone {
            says: None,
            reach: Phone::saying("").reach,
        };

        let outcome = dictate(&db, &http_client(), &broken, recording(&wav_path)).await;
        let Dictation::Failed { id: Some(id), .. } = outcome else {
            panic!("expected a saved failure, got {outcome:?}");
        };
        assert!(wav_path.exists());

        let works = Phone::saying("ship it");
        let (entry, text) = retry(&db, &http_client(), &works, id, Delivery::Inserted)
            .await
            .unwrap();
        assert_eq!(entry.status, HistoryStatus::Pasted);
        assert!(text.to_lowercase().starts_with("ship it"), "{text:?}");
        assert!(!wav_path.exists());
    }

    #[tokio::test]
    async fn silence_saves_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        let wav_path = write_wav(dir.path());
        let outcome = dictate(
            &db,
            &http_client(),
            &Phone::saying(" "),
            recording(&wav_path),
        )
        .await;
        assert_eq!(outcome, Dictation::NoSpeech);
        assert!(!wav_path.exists());
        assert!(db.list_history(None, 10, None).await.unwrap().is_empty());
    }

    #[tokio::test]
    async fn an_empty_recording_never_reaches_a_model() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        let wav_path = dir.path().join("empty.wav");
        std::fs::write(&wav_path, vec![0_u8; WAV_HEADER_BYTES]).unwrap();
        let phone = Phone::saying("made up");
        let outcome = dictate(&db, &http_client(), &phone, recording(&wav_path)).await;
        assert!(matches!(
            outcome,
            Dictation::Failed { message, .. } if message == EMPTY_RECORDING
        ));
    }

    #[test]
    fn inserted_text_always_ends_in_whitespace() {
        assert_eq!(with_separator("Ship it"), "Ship it ");
        assert_eq!(with_separator("- one\n- two\n"), "- one\n- two\n");
        assert_eq!(with_separator(""), "");
    }

    fn http_client() -> reqwest::Client {
        crate::http_client().unwrap()
    }
}
