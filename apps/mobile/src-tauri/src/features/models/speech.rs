// FilePath: apps/mobile/src-tauri/src/features/models/speech.rs
//! The phone's own speech models as the dictation pipeline sees them, over the sv-native plugin.

use sv_domain::models::{APPLE_SPEECH, GROQ_WHISPER, PHONE_VOICE_MODELS};
use sv_domain::{AppError, AppResult, Settings};
use sv_mobile::{PhoneRequest, PhoneSpeech, PhoneTranscript, Reach};
use tauri::{AppHandle, Manager, Wry};
use tauri_plugin_sv_native::{NativeBridge, ReachArgs, TranscribeArgs};

use super::model_args;

pub(crate) struct Phone<'a>(pub(crate) &'a AppHandle);

impl PhoneSpeech for Phone<'_> {
    async fn reach(&self, settings: &Settings) -> Reach {
        let args = ReachArgs {
            models: PHONE_VOICE_MODELS
                .iter()
                .map(|model| model_args(settings, model))
                .collect(),
            chosen: settings.phone_model.clone(),
            fetch_apple_speech: may_use_apple_speech(settings),
        };
        match native(self.0, move |bridge| bridge.speech_reach(args)).await {
            Ok(reach) => Reach {
                online: reach.online,
                offers_models: reach.offers_models,
                ready_models: reach.ready_models,
            },
            Err(error) => {
                tracing::warn!(%error, "the phone did not say which models are ready");
                Reach {
                    online: true,
                    ..Reach::default()
                }
            }
        }
    }

    async fn transcribe(&self, request: PhoneRequest<'_>) -> AppResult<PhoneTranscript> {
        let args = TranscribeArgs {
            model: request.model.to_owned(),
            wav_path: request.wav_path.to_string_lossy().into_owned(),
            language: request.language.map(str::to_owned),
            languages: request.languages.to_vec(),
            vocabulary: request.vocabulary.to_vec(),
        };
        let heard = native(self.0, move |bridge| bridge.transcribe(args)).await?;
        Ok(PhoneTranscript {
            text: heard.text,
            language: heard.language,
        })
    }
}

/// Apple Speech may run next: chosen, nothing chosen yet, or standing in for Groq offline. Only
/// then does the phone install its files without being asked.
fn may_use_apple_speech(settings: &Settings) -> bool {
    match settings.phone_model.as_str() {
        "" | APPLE_SPEECH => true,
        GROQ_WHISPER => settings.apple_speech_offline,
        _ => false,
    }
}

/// Runs a blocking phone call off the async workers.
pub(crate) async fn native<T: Send + 'static>(
    app: &AppHandle,
    call: impl FnOnce(&NativeBridge<Wry>) -> Result<T, String> + Send + 'static,
) -> AppResult<T> {
    let app = app.clone();
    tauri::async_runtime::spawn_blocking(move || call(&app.state::<NativeBridge<Wry>>()))
        .await
        .map_err(AppError::other)?
        .map_err(AppError::other)
}
