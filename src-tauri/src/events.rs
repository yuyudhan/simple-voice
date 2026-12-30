// FilePath: src-tauri/src/events.rs
//! Event names of docs/internal/architecture.md § 4 and the one place that emits them.

use serde::Serialize;
use tauri::{AppHandle, Emitter};

pub(crate) const DICTATION_STATE: &str = "dictation-state";
pub(crate) const HISTORY_CHANGED: &str = "history-changed";
pub(crate) const DICTIONARY_CHANGED: &str = "dictionary-changed";
pub(crate) const SETTINGS_CHANGED: &str = "settings-changed";
pub(crate) const MODEL_PROGRESS: &str = "model-progress";
pub(crate) const PERMISSIONS_CHANGED: &str = "permissions-changed";
pub(crate) const NAVIGATE: &str = "navigate";
pub(crate) const UPDATE_STATUS: &str = "update-status";
pub(crate) const DICTATION_PARTIAL: &str = "dictation-partial";
pub(crate) const SNIPPETS_CHANGED: &str = "snippets-changed";
pub(crate) const MEETING_STATE: &str = "meeting-state";
pub(crate) const MEETING_PROGRESS: &str = "meeting-progress";
pub(crate) const MEETINGS_CHANGED: &str = "meetings-changed";
/// A model was downloaded or deleted, or the engine helper came up; readiness shown anywhere is
/// stale.
pub(crate) const MODELS_CHANGED: &str = "models-changed";
/// The engine helper started, came up or went down (`EngineStatus`).
pub(crate) const ENGINE_STATUS: &str = "engine-status";
/// What is wrong right now, each issue with its words and fixes (`Health`).
pub(crate) const HEALTH_CHANGED: &str = "health-changed";
/// The published recommendations changed, or the user put one away; the list is stale.
pub(crate) const RECOMMENDATIONS_CHANGED: &str = "recommendations-changed";

/// Emits to every window. A failed emit only means no webview is listening, so it is logged.
pub(crate) fn emit<S: Serialize + Clone>(app: &AppHandle, event: &str, payload: S) {
    if let Err(error) = app.emit(event, payload) {
        tracing::warn!(%error, event, "emit failed");
    }
}

pub(crate) fn emit_to<S: Serialize + Clone>(app: &AppHandle, label: &str, event: &str, payload: S) {
    if let Err(error) = app.emit_to(label, event, payload) {
        tracing::warn!(%error, event, label, "emit failed");
    }
}

pub(crate) fn history_changed(app: &AppHandle) {
    emit(app, HISTORY_CHANGED, ());
}

pub(crate) fn dictionary_changed(app: &AppHandle) {
    emit(app, DICTIONARY_CHANGED, ());
}
