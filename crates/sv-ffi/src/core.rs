// FilePath: crates/sv-ffi/src/core.rs
//! Process-wide state for the keyboard: a runtime, the shared database and an HTTPS client,
//! created on first use and kept for the life of the keyboard process. Every answer is JSON for
//! Kotlin's `org.json`.

use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use serde::Serialize;
use sv_domain::{AppError, AppResult, KeyboardStyle, Settings};
use sv_mobile::{
    Delivery, Dictation, EditRequest, KeyboardStatus, PhoneRequest, PhoneSpeech, PhoneTranscript,
    Reach, Recording,
};
use sv_storage::Db;
use tokio::runtime::Runtime;

#[derive(Debug)]
struct Core {
    runtime: Runtime,
    db: Db,
    http: reqwest::Client,
}

/// The Android keyboard has no speech model on the phone: every dictation goes to Groq. The
/// keyboard checks the connection before it records.
struct NoPhoneModels {
    online: bool,
}

impl PhoneSpeech for NoPhoneModels {
    async fn reach(&self, _: &Settings) -> Reach {
        Reach {
            online: self.online,
            ..Reach::default()
        }
    }

    async fn transcribe(&self, request: PhoneRequest<'_>) -> AppResult<PhoneTranscript> {
        Err(AppError::invalid(format!(
            "{} does not run on Android",
            request.model
        )))
    }
}

static CORE: OnceLock<Core> = OnceLock::new();

const STARTING: &str = "Simple Voice is still starting";

/// Opens the database the app uses, in the app's private data directory. Repeated calls after
/// a successful one do nothing.
pub(crate) fn init(data_dir: &Path) -> AppResult<()> {
    if CORE.get().is_some() {
        return Ok(());
    }
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .map_err(AppError::other)?;
    let db = runtime.block_on(Db::open_at(data_dir))?;
    let http = sv_mobile::http_client()?;
    // A keyboard instance racing another init keeps whichever finished first; both opened the
    // same file, so dropping the loser's handle is harmless.
    let _ = CORE.set(Core { runtime, db, http });
    Ok(())
}

pub(crate) fn status(online: bool) -> String {
    match CORE.get() {
        Some(core) => json(&core.runtime.block_on(sv_mobile::keyboard_status(
            &core.db,
            &NoPhoneModels { online },
        ))),
        None => json(&KeyboardStatus {
            line: STARTING.to_owned(),
            ready: false,
            needs_key: false,
            max_seconds: 0,
            // Not ready, so nothing records; the real limit arrives with the first status.
            edit_max_chars: 0,
            // The settings are not read yet; the user's size arrives with the first status.
            keyboard_style: KeyboardStyle::default(),
            full_keyboard: true,
            keyboard_haptics: true,
            live_model: None,
        }),
    }
}

pub(crate) fn dictate(
    wav_path: PathBuf,
    duration_ms: i64,
    app_name: Option<String>,
    app_id: Option<String>,
) -> String {
    let Some(core) = CORE.get() else {
        return not_started();
    };
    let recording = Recording {
        wav_path,
        duration_ms,
        app_name,
        app_id,
    };
    json(&core.runtime.block_on(sv_mobile::dictate(
        &core.db,
        &core.http,
        &NoPhoneModels { online: true },
        recording,
    )))
}

/// Retries a failed dictation for the cursor; the answer has the same shape as a dictation.
pub(crate) fn retry(id: i64) -> String {
    let Some(core) = CORE.get() else {
        return not_started();
    };
    let retried = core.runtime.block_on(sv_mobile::retry(
        &core.db,
        &core.http,
        &NoPhoneModels { online: true },
        id,
        Delivery::Inserted,
    ));
    json(&match retried {
        Ok((entry, text)) => Dictation::Text {
            id: entry.id,
            text,
            unformatted: false,
        },
        Err(error) => Dictation::Failed {
            id: Some(id),
            message: error.to_string(),
        },
    })
}

/// Rewrites `selection` by the instruction recorded in `recording`; `retry_of` is the failed
/// attempt's history row when the keyboard retries one. The answer has the shape of a
/// dictation's, without `unformatted`.
pub(crate) fn edit(selection: String, recording: Recording, retry_of: Option<i64>) -> String {
    let Some(core) = CORE.get() else {
        return not_started();
    };
    let request = EditRequest {
        selection,
        recording,
        retry_of,
    };
    json(
        &core
            .runtime
            .block_on(sv_mobile::edit(&core.db, &core.http, request)),
    )
}

/// Records that the text of dictation `id` never reached its field.
pub(crate) fn mark_not_inserted(id: i64, reason: &str) {
    if let Some(core) = CORE.get() {
        if let Err(error) = core
            .runtime
            .block_on(core.db.mark_history_not_pasted(id, reason))
        {
            tracing::warn!(%error, id, "could not mark the dictation as not pasted");
        }
    }
}

fn not_started() -> String {
    json(&Dictation::Failed {
        id: None,
        message: STARTING.to_owned(),
    })
}

fn json(value: &impl Serialize) -> String {
    serde_json::to_string(value).unwrap_or_else(|error| {
        tracing::error!(%error, "could not encode an answer for the keyboard");
        r#"{"kind":"failed","message":"Simple Voice could not answer the keyboard"}"#.to_owned()
    })
}
