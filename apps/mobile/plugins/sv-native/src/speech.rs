// FilePath: apps/mobile/plugins/sv-native/src/speech.rs
//! Speech models that run on the phone, answered by Swift on iPhone. Every call blocks until
//! the phone answers (a download or a transcription can take a while): call it from a blocking
//! task. Android has no such models yet, so its answers say so.

use serde::{Deserialize, Serialize};
use tauri::Runtime;

use crate::NativeBridge;

/// Which models can transcribe right now.
#[derive(Debug, Clone, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SpeechReach {
    pub online: bool,
    /// The phone has models of its own to offer.
    pub offers_models: bool,
    pub ready_models: Vec<String>,
}

/// What to check; `fetch` lets the phone install Apple Speech's files when they are missing.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReachArgs {
    pub models: Vec<ModelArgs>,
    /// The voice the settings name, loaded ahead of a session's first dictation.
    pub chosen: String,
    pub fetch_apple_speech: bool,
}

/// A model and the one language it is told, for models whose files depend on it.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelArgs {
    pub model: String,
    pub language: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TranscribeArgs {
    pub model: String,
    pub wav_path: String,
    pub language: Option<String>,
    pub languages: Vec<String>,
    pub vocabulary: Vec<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Transcript {
    pub text: String,
    pub language: Option<String>,
}

/// One model's state, in the desktop engine's words (docs/internal/architecture.md § 6).
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SpeechModelStatus {
    /// `ready`, `not_downloaded` or `unsupported`.
    pub status: String,
    pub size_bytes: Option<u64>,
    pub reason: Option<String>,
    pub license: Option<String>,
    pub source: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
struct DownloadProgress {
    fraction: f32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct DownloadArgs {
    #[serde(flatten)]
    model: ModelArgs,
    progress: tauri::ipc::Channel<serde_json::Value>,
}

impl<R: Runtime> NativeBridge<R> {
    /// Where a dictation can be transcribed now. Android transcribes with Groq only, and its
    /// keyboard checks the connection itself.
    pub fn speech_reach(&self, args: ReachArgs) -> Result<SpeechReach, String> {
        if cfg!(target_os = "android") {
            return Ok(SpeechReach {
                online: true,
                ..SpeechReach::default()
            });
        }
        self.ask_with("speechReach", args)
    }

    pub fn transcribe(&self, args: TranscribeArgs) -> Result<Transcript, String> {
        self.ask_with("transcribe", args)
    }

    pub fn speech_model_status(&self, model: ModelArgs) -> Result<SpeechModelStatus, String> {
        self.ask_with("modelStatus", model)
    }

    /// Returns once the model is on the phone; `on_progress` gets fractions of 1 meanwhile.
    pub fn download_speech_model(
        &self,
        model: ModelArgs,
        on_progress: impl Fn(f32) + Send + Sync + 'static,
    ) -> Result<(), String> {
        let progress = tauri::ipc::Channel::new(move |body| {
            if let Ok(DownloadProgress { fraction }) = body.deserialize() {
                on_progress(fraction);
            }
            Ok(())
        });
        self.ask_with::<serde_json::Value>("downloadModel", DownloadArgs { model, progress })
            .map(|_| ())
    }

    pub fn delete_speech_model(&self, model: ModelArgs) -> Result<(), String> {
        self.ask_with::<serde_json::Value>("deleteModel", model)
            .map(|_| ())
    }
}
