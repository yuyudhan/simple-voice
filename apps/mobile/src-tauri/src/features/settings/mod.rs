// FilePath: apps/mobile/src-tauri/src/features/settings/mod.rs
//! Settings commands. Unlike the desktop app, a change has no system side effects (no
//! shortcuts, Dock or login item), so a patch is simply stored and announced. The Groq key uses
//! the desktop's commands and storage (`sv_storage::secrets`, beside the phone's database), so
//! the shared key card works unchanged.

use serde::Serialize;
use sv_domain::languages::{language_infos, LanguageInfo};
use sv_domain::{AppError, AppResult, KnownApp, Settings, SettingsPatch};
use sv_storage::secrets::{Secret, GROQ_API_KEY};
use tauri::{AppHandle, State};

use crate::events;
use crate::features::session;
use crate::state::AppState;

/// Most apps the per-app style picker lists, as on the desktop.
const KNOWN_APPS_LIMIT: i64 = 100;

/// Whether a Groq key is saved; the key itself never leaves the backend.
#[derive(Debug, Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct GroqKeyStatus {
    saved: bool,
}

#[tauri::command]
pub(crate) async fn get_settings(state: State<'_, AppState>) -> AppResult<Settings> {
    state.db()?.settings().await
}

#[tauri::command]
pub(crate) async fn update_settings(
    app: AppHandle,
    state: State<'_, AppState>,
    patch: SettingsPatch,
) -> AppResult<Settings> {
    let settings = state.db()?.update_settings(patch).await?;
    events::emit(&app, events::SETTINGS_CHANGED, settings.clone());
    session::refresh(&app);
    Ok(settings)
}

#[tauri::command]
pub(crate) async fn groq_key_status(state: State<'_, AppState>) -> AppResult<GroqKeyStatus> {
    let saved = sv_mobile::groq_key(state.db()?).await?.is_some();
    Ok(GroqKeyStatus { saved })
}

/// Checks `key` with Groq, then saves it for the keyboards and the formatting pass.
#[tauri::command]
pub(crate) async fn save_groq_api_key(
    app: AppHandle,
    state: State<'_, AppState>,
    key: String,
) -> AppResult<GroqKeyStatus> {
    let key = key.trim().to_owned();
    if key.is_empty() || key.chars().any(char::is_whitespace) {
        return Err(AppError::invalid("Enter a Groq API key"));
    }
    sv_cloud::groq_verify_key(state.http()?, &key).await?;
    let secret = key_file(&state).await?;
    blocking(move || secret.write(&key)).await?;
    session::refresh(&app);
    Ok(GroqKeyStatus { saved: true })
}

#[tauri::command]
pub(crate) async fn remove_groq_api_key(
    app: AppHandle,
    state: State<'_, AppState>,
) -> AppResult<GroqKeyStatus> {
    let secret = key_file(&state).await?;
    blocking(move || secret.delete()).await?;
    session::refresh(&app);
    Ok(GroqKeyStatus { saved: false })
}

async fn key_file(state: &AppState) -> AppResult<Secret> {
    Ok(state.db()?.secret(GROQ_API_KEY).await)
}

/// File access blocks, so it runs off the async workers.
async fn blocking(work: impl FnOnce() -> AppResult<()> + Send + 'static) -> AppResult<()> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|error| AppError::other(format!("Groq key access stopped: {error}")))?
}

/// Apps dictated into, newest first, for per-app styles. A phone has no frontmost app to add.
#[tauri::command]
pub(crate) async fn list_known_apps(state: State<'_, AppState>) -> AppResult<Vec<KnownApp>> {
    state.db()?.known_apps(KNOWN_APPS_LIMIT).await
}

/// The dictation languages the picker offers, from the registry settings validation checks.
#[tauri::command]
pub(crate) fn list_languages() -> Vec<LanguageInfo> {
    language_infos()
}
