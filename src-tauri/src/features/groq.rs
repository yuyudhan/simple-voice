// FilePath: src-tauri/src/features/groq.rs
//! The optional Groq provider's key and requests. The user's own API key is kept by the app
//! itself (`sv_storage::secrets`: an owner-only file in the data directory; never in the
//! database, logs or settings), read the first time Groq is used or its key card is shown, and
//! cached in memory. Nothing here touches the macOS Keychain or a desktop keyring, so no system
//! password prompt can appear. Settings saves a key only after Groq accepts it.

use std::fmt;
use std::time::Duration;

use serde::Serialize;
use sv_domain::{AppError, AppResult};
use sv_storage::secrets::Secret;
use sv_text::PolishPrompt;
use tauri::State;

use crate::features::health;
use crate::features::llm::Reply;
use crate::state::AppState;

/// File of the saved key under the data directory (`.simplevoice-dev` for debug builds, so the
/// development build never reads the release's key).
const KEY_FILE: &str = sv_storage::secrets::GROQ_API_KEY;

pub(crate) const NO_KEY: &str = "Add your Groq API key in Settings to use Groq.";

/// The key as last read from or written to its file: `None` until the first read, `Some(None)`
/// when no key is saved. Its `Debug` never prints the key.
#[derive(Default)]
pub(crate) struct KeyCache(tokio::sync::Mutex<Option<Option<String>>>);

impl fmt::Debug for KeyCache {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("KeyCache(<redacted>)")
    }
}

/// Whether a Groq key is saved, and its last four characters so the user can tell which key it
/// is; the rest of the key never leaves the backend.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct GroqKeyStatus {
    saved: bool,
    last4: Option<String>,
}

impl GroqKeyStatus {
    fn of(key: Option<&str>) -> Self {
        Self {
            saved: key.is_some(),
            last4: key.map(|key| {
                let skip = key.chars().count().saturating_sub(4);
                key.chars().skip(skip).collect()
            }),
        }
    }
}

/// The saved key, `None` when there is none. The first call reads the key file; later calls use
/// the cached copy.
pub(crate) async fn key(state: &AppState) -> AppResult<Option<String>> {
    let mut cached = state.groq_key.0.lock().await;
    if let Some(known) = cached.as_ref() {
        return Ok(known.clone());
    }
    let read = blocking(read_key).await?;
    *cached = Some(read.clone());
    Ok(read)
}

/// One Groq chat completion with the saved key.
pub(crate) async fn chat(
    state: &AppState,
    model: &str,
    prompt: &PolishPrompt,
    max_tokens: u32,
    limit: Duration,
) -> Result<Reply, String> {
    let key = key(state)
        .await
        .map_err(|error| error.to_string())?
        .ok_or_else(|| NO_KEY.to_owned())?;
    let chat = sv_cloud::GroqChat { key: &key, model };
    let reply = sv_cloud::chat_completion(&state.http, &chat, prompt, max_tokens, limit).await?;
    Ok(Reply {
        text: reply.text,
        finished: reply.finished,
    })
}

#[tauri::command]
pub(crate) async fn groq_key_status(state: State<'_, AppState>) -> AppResult<GroqKeyStatus> {
    Ok(GroqKeyStatus::of(key(&state).await?.as_deref()))
}

/// Checks `key` with Groq, then saves it, replacing any earlier one.
#[tauri::command]
pub(crate) async fn save_groq_api_key(
    state: State<'_, AppState>,
    key: String,
) -> AppResult<GroqKeyStatus> {
    let key = normalize_key(&key).ok_or_else(|| AppError::invalid("Enter a Groq API key"))?;
    sv_cloud::groq_verify_key(&state.http, &key).await?;
    let mut cached = state.groq_key.0.lock().await;
    let stored = key.clone();
    blocking(move || write_key(&stored)).await?;
    let status = GroqKeyStatus::of(Some(&key));
    *cached = Some(Some(key));
    health::provider_key(&state, true);
    Ok(status)
}

/// Deletes the saved key. Groq choices stay selected and fall back to the on-device models.
#[tauri::command]
pub(crate) async fn remove_groq_api_key(state: State<'_, AppState>) -> AppResult<GroqKeyStatus> {
    let mut cached = state.groq_key.0.lock().await;
    blocking(delete_key).await?;
    *cached = Some(None);
    health::provider_key(&state, false);
    Ok(GroqKeyStatus::of(None))
}

/// Trimmed; `None` for a blank key or one with inner whitespace (a paste that caught more).
fn normalize_key(key: &str) -> Option<String> {
    let key = key.trim();
    (!key.is_empty() && !key.chars().any(char::is_whitespace)).then(|| key.to_owned())
}

/// File access blocks, so it runs off the async workers.
async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> AppResult<T> + Send + 'static,
) -> AppResult<T> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|error| AppError::other(format!("Groq key access stopped: {error}")))?
}

fn key_file() -> AppResult<Secret> {
    Secret::named(KEY_FILE)
}

fn read_key() -> AppResult<Option<String>> {
    let saved = key_file()?
        .read()
        .map_err(|error| key_error("read", &error))?;
    Ok(saved.and_then(|key| normalize_key(&key)))
}

fn write_key(key: &str) -> AppResult<()> {
    key_file()?
        .write(key)
        .map_err(|error| key_error("save", &error))
}

fn delete_key() -> AppResult<()> {
    key_file()?
        .delete()
        .map_err(|error| key_error("remove", &error))
}

fn key_error(action: &str, error: &AppError) -> AppError {
    AppError::other(format!("Could not {action} the Groq API key: {error}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_trimmed_and_blank_or_broken_pastes_refused() {
        assert_eq!(
            normalize_key("  gsk_abc123 \n").as_deref(),
            Some("gsk_abc123")
        );
        assert_eq!(normalize_key("   "), None);
        assert_eq!(normalize_key("gsk_abc 123"), None);
    }

    /// The key used to live in the login Keychain, where reading it could show a macOS password
    /// prompt (T934). The app keeps it in its own storage now and must not link the Keychain
    /// API again. (Separate release and development keys: the data directories differ, see
    /// `sv_storage::paths`.)
    #[test]
    fn the_app_never_uses_the_keychain() {
        let manifests = [
            include_str!("../../Cargo.toml"),
            include_str!("../../../Cargo.toml"),
        ];
        for manifest in manifests {
            assert!(!manifest.contains("security-framework"), "{manifest}");
        }
        assert_eq!(KEY_FILE, "groq-api-key");
    }

    #[test]
    fn the_key_cache_never_prints_the_key() {
        let cache = KeyCache(tokio::sync::Mutex::new(Some(Some("gsk_secret".to_owned()))));
        assert!(!format!("{cache:?}").contains("gsk_secret"));
    }

    #[test]
    fn the_status_names_only_the_keys_last_four_characters() {
        let status = GroqKeyStatus::of(Some("example-groq-key-0123456789WXYZ"));
        assert!(status.saved);
        assert_eq!(status.last4.as_deref(), Some("WXYZ"));
        let json = serde_json::to_string(&status).unwrap_or_default();
        assert_eq!(json, r#"{"saved":true,"last4":"WXYZ"}"#);

        let none = GroqKeyStatus::of(None);
        assert!(!none.saved);
        assert_eq!(none.last4, None);
    }
}
