// FilePath: apps/mobile/src-tauri/src/features/dictionary/mod.rs
//! Personal dictionary: words that bias recognition and `phrase -> replacement` rules.

use sv_domain::{AppResult, DictionaryEntry, ImportSummary, VocabularyPackInfo};
use tauri::{AppHandle, State};
use tauri_plugin_fs::FilePath;

use crate::state::AppState;

mod files;
pub(crate) mod opened;

#[tauri::command]
pub(crate) async fn list_dictionary(state: State<'_, AppState>) -> AppResult<Vec<DictionaryEntry>> {
    state.db()?.dictionary().await
}

#[tauri::command]
pub(crate) async fn add_dictionary_entry(
    state: State<'_, AppState>,
    phrase: String,
    replacement: Option<String>,
) -> AppResult<DictionaryEntry> {
    state.db()?.add_dictionary_entry(phrase, replacement).await
}

#[tauri::command]
pub(crate) async fn update_dictionary_entry(
    state: State<'_, AppState>,
    id: i64,
    phrase: String,
    replacement: Option<String>,
) -> AppResult<DictionaryEntry> {
    state
        .db()?
        .update_dictionary_entry(id, phrase, replacement)
        .await
}

#[tauri::command]
pub(crate) async fn delete_dictionary_entry(state: State<'_, AppState>, id: i64) -> AppResult<()> {
    state.db()?.delete_dictionary_entry(id).await
}

/// Imports a vocabulary file: bare words, `heard -> written` rules, `#` comments.
#[tauri::command]
pub(crate) async fn import_vocabulary(
    app: AppHandle,
    state: State<'_, AppState>,
    path: FilePath,
) -> AppResult<ImportSummary> {
    let text = files::read(app, path).await?;
    state.db()?.import_vocabulary(&text).await
}

/// The built-in vocabulary packs the Dictionary page offers beside the personal words.
#[tauri::command]
pub(crate) fn list_vocabulary_packs() -> Vec<VocabularyPackInfo> {
    sv_text::vocabulary_pack_infos()
}

/// Writes the whole dictionary as a vocabulary file `import_vocabulary` reads back.
#[tauri::command]
pub(crate) async fn export_vocabulary(
    app: AppHandle,
    state: State<'_, AppState>,
    path: FilePath,
) -> AppResult<()> {
    let today = chrono::Local::now().date_naive();
    let text = state.db()?.export_vocabulary(today).await?;
    files::write(app, path, text).await
}
