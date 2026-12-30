// FilePath: apps/mobile/src-tauri/src/features/models/mod.rs
//! The voice model picker: Groq beside the models that run on the phone, with their download
//! and deletion. It answers the desktop's model commands and events, so the shared model rows
//! work unchanged.

pub(crate) mod speech;

use sv_domain::catalog::{engine_language, CatalogEntry, CATALOG};
use sv_domain::models::{model_name, APPLE_SPEECH, GROQ_WHISPER, PHONE_VOICE_MODELS};
use sv_domain::{
    AppError, AppResult, ModelInfo, ModelKind, ModelProgress, ModelProgressStatus, ModelProvider,
    ModelStatus, Settings,
};
use sv_mobile::{KeyboardStatus, PhoneSpeech};
use tauri::{AppHandle, Manager, State};
use tauri_plugin_sv_native::{ModelArgs, SpeechModelStatus};

use self::speech::{native, Phone};
use crate::events;
use crate::features::session;
use crate::state::AppState;

/// Groq first, then the phone's own models in the order `PHONE_VOICE_MODELS` lists them. A phone
/// without its own models gets Groq alone.
#[tauri::command]
pub(crate) async fn list_models(
    app: AppHandle,
    state: State<'_, AppState>,
) -> AppResult<Vec<ModelInfo>> {
    let settings = state.db()?.settings().await?;
    let mut models = vec![groq()];
    if Phone(&app).reach(&settings).await.offers_models {
        for id in PHONE_VOICE_MODELS {
            if let Some(entry) = CATALOG.iter().find(|entry| entry.id == *id) {
                models.push(phone_model(&app, &state, &settings, entry).await);
            }
        }
    }
    Ok(models)
}

fn groq() -> ModelInfo {
    ModelInfo {
        id: GROQ_WHISPER.to_owned(),
        kind: ModelKind::Transcription,
        provider: ModelProvider::Groq,
        name: name(GROQ_WHISPER),
        subtitle: "Sends your voice to Groq. Needs internet and your own key".to_owned(),
        speed: 85,
        accuracy: 95,
        languages: "99 languages, incl. Hindi and Hinglish".to_owned(),
        size_mb: None,
        status: ModelStatus::Ready,
        reason: None,
        progress: None,
        license: None,
        source: None,
        streaming: false,
    }
}

async fn phone_model(
    app: &AppHandle,
    state: &AppState,
    settings: &Settings,
    entry: &CatalogEntry,
) -> ModelInfo {
    let mut info = ModelInfo {
        id: entry.id.to_owned(),
        kind: entry.kind,
        provider: entry.provider,
        name: name(entry.id),
        subtitle: subtitle(entry).to_owned(),
        speed: entry.speed,
        accuracy: entry.accuracy,
        languages: entry.languages.to_owned(),
        size_mb: entry.size_mb,
        status: ModelStatus::Unsupported,
        reason: None,
        progress: None,
        license: None,
        source: None,
        streaming: false,
    };
    let args = model_args(settings, entry.id);
    match native(app, move |bridge| bridge.speech_model_status(args)).await {
        Ok(status) => describe(&mut info, status),
        Err(error) => info.reason = Some(error.to_string()),
    }
    if let Some(fraction) = state.downloads().get(entry.id).copied() {
        info.status = ModelStatus::Downloading;
        info.progress = Some(fraction);
    }
    info
}

fn describe(info: &mut ModelInfo, status: SpeechModelStatus) {
    info.status = match status.status.as_str() {
        "ready" => ModelStatus::Ready,
        "not_downloaded" => ModelStatus::NotDownloaded,
        _ => ModelStatus::Unsupported,
    };
    info.reason = status.reason;
    info.license = status.license;
    info.source = status.source;
    if let Some(bytes) = status.size_bytes {
        info.size_mb = u32::try_from(bytes.div_ceil(1_000_000))
            .ok()
            .or(info.size_mb);
    }
}

/// The catalogue describes the models on a Mac.
fn subtitle(entry: &CatalogEntry) -> &'static str {
    match entry.id {
        APPLE_SPEECH => "Built into the iPhone, iOS 26 or later",
        _ => entry.subtitle,
    }
}

fn name(id: &str) -> String {
    model_name(id).unwrap_or(id).to_owned()
}

pub(crate) fn model_args(settings: &Settings, model: &str) -> ModelArgs {
    ModelArgs {
        model: model.to_owned(),
        language: engine_language(settings, model).map(str::to_owned),
    }
}

/// What the keyboard's bar says now; setup reads from it whether a voice is ready.
#[tauri::command]
pub(crate) async fn voice_status(
    app: AppHandle,
    state: State<'_, AppState>,
) -> AppResult<KeyboardStatus> {
    Ok(sv_mobile::keyboard_status(state.db()?, &Phone(&app)).await)
}

/// Starts the download and returns; progress and the result arrive as `model-progress` events.
#[tauri::command]
pub(crate) async fn download_model(
    app: AppHandle,
    state: State<'_, AppState>,
    id: String,
) -> AppResult<()> {
    check_phone_model(&id)?;
    let args = model_args(&state.db()?.settings().await?, &id);
    if !state.start_download(&id) {
        return Err(AppError::invalid("This model is already downloading"));
    }
    progress(&app, &id, 0.0, ModelProgressStatus::Downloading, None);
    tauri::async_runtime::spawn(async move {
        let reporter = {
            let (app, id) = (app.clone(), id.clone());
            move |fraction: f32| {
                let fraction = fraction.clamp(0.0, 1.0);
                if let Some(entry) = app.state::<AppState>().downloads().get_mut(&id) {
                    *entry = fraction;
                }
                progress(&app, &id, fraction, ModelProgressStatus::Downloading, None);
            }
        };
        let result = native(&app, move |bridge| {
            bridge.download_speech_model(args, reporter)
        })
        .await;
        app.state::<AppState>().downloads().remove(&id);
        match result {
            Ok(()) => {
                progress(&app, &id, 1.0, ModelProgressStatus::Ready, None);
                events::emit(&app, events::MODELS_CHANGED, ());
                session::refresh(&app);
            }
            Err(error) => {
                tracing::warn!(%error, model = %id, "model download failed");
                let message = Some(error.to_string());
                progress(&app, &id, 0.0, ModelProgressStatus::Failed, message);
            }
        }
    });
    Ok(())
}

#[tauri::command]
pub(crate) async fn delete_model(
    app: AppHandle,
    state: State<'_, AppState>,
    id: String,
) -> AppResult<()> {
    check_phone_model(&id)?;
    let settings = state.db()?.settings().await?;
    if settings.phone_model == id {
        return Err(AppError::invalid(
            "This model is in use. Choose another voice model before deleting it.",
        ));
    }
    if state.downloads().contains_key(&id) {
        return Err(AppError::invalid("This model is still downloading"));
    }
    let args = model_args(&settings, &id);
    native(&app, move |bridge| bridge.delete_speech_model(args)).await?;
    events::emit(&app, events::MODELS_CHANGED, ());
    Ok(())
}

fn check_phone_model(id: &str) -> AppResult<()> {
    if PHONE_VOICE_MODELS.contains(&id) {
        return Ok(());
    }
    Err(AppError::invalid(format!("{id} does not run on phones")))
}

fn progress(
    app: &AppHandle,
    id: &str,
    fraction: f32,
    status: ModelProgressStatus,
    message: Option<String>,
) {
    let payload = ModelProgress {
        id: id.to_owned(),
        fraction,
        status,
        message,
    };
    events::emit(app, events::MODEL_PROGRESS, payload);
}
