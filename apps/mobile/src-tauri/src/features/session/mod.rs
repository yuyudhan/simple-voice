// FilePath: apps/mobile/src-tauri/src/features/session/mod.rs
//! iPhone dictation (MB-7). The keyboard cannot record, so the app's Swift session records for
//! it and asks Rust, through the sv-native bridge, for the status line and for each dictation.
//! On Android the bridge carries nothing and this module stays idle.

use std::path::Path;

use serde::Serialize;
use serde_json::Value;
use sv_domain::{AppError, AppResult};
use sv_mobile::{Delivery, Dictation, KeyboardStatus, Recording};
use tauri::{AppHandle, Manager};
use tauri_plugin_sv_native::{NativeBridge, NativeRequest, ReadySession};

use crate::events;
use crate::features::models::speech::{native, Phone};
use crate::state::AppState;

/// Not inserted because no keyboard confirmed it; the app copied it instead (D-15).
const COPIED_INSTEAD: &str = "The text field closed first; the text was copied";

/// How long the keyboard can still record without opening the app.
#[tauri::command]
pub(crate) async fn get_ready_session(app: AppHandle) -> AppResult<ReadySession> {
    native(&app, |bridge| bridge.ready_session()).await
}

/// Lets go of the microphone now.
#[tauri::command]
pub(crate) async fn end_ready_session(app: AppHandle) -> AppResult<()> {
    native(&app, |bridge| bridge.end_ready_session()).await
}

/// Someone may talk for a long while, with pauses: the app stops only a recording that was
/// forgotten (D-13). About 58 MB of sound.
const LONGEST_RECORDING_SECONDS: u32 = 30 * 60;

/// Rust's answer to Swift's `status`: the keyboard line plus the session length.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct NativeStatus {
    #[serde(flatten)]
    status: KeyboardStatus,
    session_minutes: u32,
}

/// Hands Swift the channel its requests arrive on.
pub(crate) fn listen(app: &AppHandle) {
    let app = app.clone();
    // `listen` waits for Swift to take the channel; never wait on the thread that starts the app.
    std::thread::spawn(move || {
        let handler = app.clone();
        app.state::<NativeBridge<tauri::Wry>>()
            .listen(move |id, request| {
                let app = handler.clone();
                tauri::async_runtime::spawn(async move {
                    let body = answer(&app, request).await;
                    send(app, id, body);
                });
            });
    });
}

/// Tells Swift to fetch a fresh status line, after a settings or Groq key change.
pub(crate) fn refresh(app: &AppHandle) {
    let app = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<NativeBridge<tauri::Wry>>().refresh();
    });
}

fn send(app: AppHandle, id: u64, body: Value) {
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<NativeBridge<tauri::Wry>>().reply(id, &body);
    });
}

async fn answer(app: &AppHandle, request: NativeRequest) -> Value {
    let state = app.state::<AppState>();
    let result = match request {
        NativeRequest::Status => status(app, &state).await,
        NativeRequest::Dictate {
            wav_path,
            duration_ms,
        } => dictate(app, &state, recording(wav_path, duration_ms)).await,
        NativeRequest::Retry { history_id } => retry(app, &state, history_id).await,
        NativeRequest::Recover {
            audio_dir,
            started_ms,
        } => recover(app, &state, &audio_dir, started_ms).await,
        NativeRequest::NotInserted { history_id } => not_inserted(app, &state, history_id).await,
    };
    result.unwrap_or_else(|error| {
        to_json(&Dictation::Failed {
            id: None,
            message: error.to_string(),
        })
        .unwrap_or(Value::Null)
    })
}

async fn status(app: &AppHandle, state: &AppState) -> AppResult<Value> {
    let db = state.db()?;
    let mut status = sv_mobile::keyboard_status(db, &Phone(app)).await;
    status.max_seconds = LONGEST_RECORDING_SECONDS;
    let session_minutes = db.settings().await?.session_minutes;
    to_json(&NativeStatus {
        status,
        session_minutes,
    })
}

async fn dictate(app: &AppHandle, state: &AppState, recording: Recording) -> AppResult<Value> {
    let dictation = sv_mobile::dictate(state.db()?, state.http()?, &Phone(app), recording).await;
    events::emit(app, events::HISTORY_CHANGED, ());
    to_json(&dictation)
}

async fn retry(app: &AppHandle, state: &AppState, id: i64) -> AppResult<Value> {
    let outcome = sv_mobile::retry(
        state.db()?,
        state.http()?,
        &Phone(app),
        id,
        Delivery::Inserted,
    )
    .await;
    events::emit(app, events::HISTORY_CHANGED, ());
    let dictation = match outcome {
        Ok((entry, text)) => Dictation::Text {
            id: entry.id,
            text,
            unformatted: false,
        },
        Err(error) => Dictation::Failed {
            // Deleted from history meanwhile: there is nothing left to retry.
            id: (!matches!(error, AppError::NotFound(_))).then_some(id),
            message: error.to_string(),
        },
    };
    to_json(&dictation)
}

/// Takes in the recordings an earlier run left; answers the newest one's history id or null.
async fn recover(
    app: &AppHandle,
    state: &AppState,
    audio_dir: &str,
    started_ms: i64,
) -> AppResult<Value> {
    let newest = sv_mobile::recover(state.db()?, Path::new(audio_dir), started_ms).await?;
    if newest.is_some() {
        events::emit(app, events::HISTORY_CHANGED, ());
    }
    to_json(&newest)
}

async fn not_inserted(app: &AppHandle, state: &AppState, id: i64) -> AppResult<Value> {
    state
        .db()?
        .mark_history_not_pasted(id, COPIED_INSTEAD)
        .await?;
    events::emit(app, events::HISTORY_CHANGED, ());
    Ok(Value::Null)
}

/// The keyboard cannot tell which app it is typing in on iPhone, so the app is unknown.
fn recording(wav_path: String, duration_ms: i64) -> Recording {
    Recording {
        wav_path: wav_path.into(),
        duration_ms,
        app_name: None,
        app_id: None,
    }
}

fn to_json(value: &impl Serialize) -> AppResult<Value> {
    serde_json::to_value(value).map_err(AppError::other)
}
