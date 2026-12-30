// FilePath: crates/sv-mobile/src/ears.rs
//! What hears a recording: Groq Whisper, in pieces when it is long, or a model on the phone; and
//! the Groq formatting pass for what Groq heard.

use std::path::Path;
use std::time::Instant;

use bytes::Bytes;
use sv_cloud::{GroqChat, GroqWhisper};
use sv_domain::catalog::engine_language;
use sv_domain::models::TINY_ASR;
use sv_domain::{AppError, AppResult, PostProcessing, Settings, Style};
use sv_storage::Db;
use sv_text::{PolishOutcome, PolishTarget, Vocabulary};

use crate::pieces::{hear_in_pieces, is_passing, HEADER_BYTES};
use crate::pipeline::{elapsed_ms, groq_key, EMPTY_RECORDING};
use crate::voice::{choose, PhoneRequest, PhoneSpeech, Reach, Voice, NO_GROQ_KEY};

/// Formatting only shortens a transcript, so its reply fits comfortably.
const POLISH_MAX_TOKENS: u32 = 2048;

pub(crate) struct Heard {
    pub(crate) text: String,
    pub(crate) language: Option<String>,
    pub(crate) ms: i64,
    /// Transcribed on the phone, not by Groq.
    pub(crate) on_phone: bool,
}

/// What turning a recording into finished text needs.
pub(crate) struct Ears<'a, P> {
    pub(crate) db: &'a Db,
    pub(crate) http: &'a reqwest::Client,
    pub(crate) phone: &'a P,
    pub(crate) settings: &'a Settings,
    pub(crate) vocabulary: &'a Vocabulary,
}

impl<P: PhoneSpeech> Ears<'_, P> {
    /// Hears the recording with `voice`; when Groq cannot be reached after all, with the phone's
    /// stand-in for it (MB-4), which `voice` then names.
    pub(crate) async fn hear_somehow(
        &self,
        voice: &mut Voice,
        wav_path: &Path,
    ) -> AppResult<Heard> {
        let heard = self.hear(voice, wav_path).await;
        let lost = matches!(&heard, Err(error) if *voice == Voice::Groq && is_passing(error));
        if !lost {
            return heard;
        }
        let offline = Reach {
            online: false,
            ..self.phone.reach(self.settings).await
        };
        match choose(self.settings, true, &offline) {
            Ok(stand_in) => {
                *voice = stand_in;
                self.hear(voice, wav_path).await
            }
            Err(_) => heard,
        }
    }

    /// Groq takes only so much sound at once, so a long recording goes in pieces.
    async fn hear_with_groq(&self, wav_path: &Path) -> AppResult<Heard> {
        let started = Instant::now();
        let pieces = hear_in_pieces(wav_path, |wav| {
            transcribe(self.db, self.http, self.settings, self.vocabulary, wav)
        })
        .await?;
        if pieces.is_empty() {
            return Err(AppError::invalid(EMPTY_RECORDING));
        }
        let texts: Vec<&str> = pieces.iter().map(|heard| heard.text.trim()).collect();
        let text = texts.join(" ").trim().to_owned();
        let language = pieces.into_iter().find_map(|heard| heard.language);
        Ok(Heard {
            text,
            language,
            ms: elapsed_ms(started),
            on_phone: false,
        })
    }

    async fn hear(&self, voice: &Voice, wav_path: &Path) -> AppResult<Heard> {
        let model = match voice {
            Voice::Groq => return self.hear_with_groq(wav_path).await,
            Voice::Phone(model) => model,
        };
        let size = tokio::fs::metadata(wav_path).await.map_err(AppError::io)?;
        if size.len() <= HEADER_BYTES as u64 {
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
    pub(crate) async fn polish(&self, heard: &Heard, style: Style, text: &str) -> Polish {
        if heard.on_phone {
            return Polish::NotRun;
        }
        let terms = &self.vocabulary.terms;
        post_process(self.http, self.db, self.settings, style, terms, text).await
    }
}

pub(crate) enum Polish {
    Polished(String, i64),
    NotRun,
    Unformatted(String),
}

pub(crate) async fn transcribe(
    db: &Db,
    http: &reqwest::Client,
    settings: &Settings,
    vocabulary: &Vocabulary,
    wav: impl Into<Bytes>,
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
