// FilePath: apps/mobile/src-tauri/src/features/dictionary/opened.rs
//! Vocabulary files another app handed over (AirDrop, Files, a share sheet). They wait here until
//! the user says yes: any text file can be opened this way, and its lines would become words.

use std::sync::{Mutex, MutexGuard, PoisonError};

use serde::Serialize;
use sv_domain::{AppError, AppResult, ImportSummary, VocabularyCount};
use tauri::{AppHandle, State};

use crate::events;
use crate::state::AppState;

#[derive(Debug, Default)]
pub(crate) struct OpenedFiles(Mutex<Waiting>);

/// The files in the order they came. An id tells them apart, so a yes never adds a file the user
/// has not seen.
#[derive(Debug, Default)]
struct Waiting {
    #[cfg(any(target_os = "ios", test))]
    last_id: u32,
    files: Vec<(u32, AppResult<String>)>,
}

/// What a waiting file holds.
#[derive(Debug, PartialEq, Eq, Serialize)]
pub(crate) struct OpenedVocabulary {
    id: u32,
    #[serde(flatten)]
    count: VocabularyCount,
}

impl OpenedFiles {
    fn waiting(&self) -> MutexGuard<'_, Waiting> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    #[cfg(any(target_os = "ios", test))]
    fn put(&self, text: AppResult<String>) {
        let mut waiting = self.waiting();
        waiting.last_id = waiting.last_id.wrapping_add(1);
        let id = waiting.last_id;
        waiting.files.push((id, text));
    }

    /// The first file. One that could not be read is told once and is gone.
    fn first(&self) -> AppResult<Option<OpenedVocabulary>> {
        let mut waiting = self.waiting();
        if let Some(bad) = waiting.files.iter().position(|(_, text)| text.is_err()) {
            return waiting.files.remove(bad).1.map(|_| None);
        }
        Ok(waiting.files.first().and_then(|(id, text)| {
            Some(OpenedVocabulary {
                id: *id,
                count: sv_storage::count_vocabulary(text.as_ref().ok()?),
            })
        }))
    }

    fn text(&self, wanted: u32) -> AppResult<String> {
        let waiting = self.waiting();
        let file = waiting.files.iter().find(|(id, _)| *id == wanted);
        file.map_or_else(
            || Err(AppError::NotFound("The opened file".to_owned())),
            |(_, text)| text.clone(),
        )
    }

    fn drop_file(&self, done: u32) {
        self.waiting().files.retain(|(id, _)| *id != done);
    }
}

/// Reads the files among `urls`; the keyboard's own `simplevoice://` addresses are not files.
#[cfg(target_os = "ios")]
pub(crate) fn receive(app: &AppHandle, urls: Vec<tauri::Url>) {
    use tauri::Manager;

    let files: Vec<_> = urls
        .into_iter()
        .filter(|url| url.scheme() == "file")
        .collect();
    if files.is_empty() {
        return;
    }
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        for url in files {
            let text = super::files::read(app.clone(), url.clone().into()).await;
            app.state::<OpenedFiles>().put(text);
            delete_inbox_copy(&url).await;
        }
        events::emit(&app, events::VOCABULARY_OPENED, ());
    });
}

/// iOS copies an opened file into the app's inbox and leaves the copy to the app.
#[cfg(target_os = "ios")]
async fn delete_inbox_copy(url: &tauri::Url) {
    let Ok(path) = url.to_file_path() else {
        return;
    };
    if path
        .parent()
        .is_some_and(|dir| dir.ends_with("Documents/Inbox"))
    {
        if let Err(error) = tokio::fs::remove_file(&path).await {
            tracing::warn!(%error, "could not delete the opened file's copy");
        }
    }
}

/// `None` when no file waits.
#[tauri::command(async)]
pub(crate) fn opened_vocabulary(
    files: State<'_, OpenedFiles>,
) -> AppResult<Option<OpenedVocabulary>> {
    files.first()
}

/// The user's yes to file `id`. Words the phone already has stay as they are. The file waits on
/// when the import fails.
#[tauri::command]
pub(crate) async fn import_opened_vocabulary(
    app: AppHandle,
    state: State<'_, AppState>,
    files: State<'_, OpenedFiles>,
    id: u32,
) -> AppResult<ImportSummary> {
    let summary = state.db()?.import_vocabulary(&files.text(id)?).await?;
    files.drop_file(id);
    events::emit(&app, events::DICTIONARY_CHANGED, ());
    Ok(summary)
}

#[tauri::command]
pub(crate) fn dismiss_opened_vocabulary(files: State<'_, OpenedFiles>, id: u32) {
    files.drop_file(id);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn files_wait_in_turn_until_each_is_answered() {
        let files = OpenedFiles::default();
        assert_eq!(files.first().unwrap(), None);
        files.put(Ok("# note\nSienzo\nsienso -> Sienzo\nTauri\n".to_owned()));
        files.put(Ok("Ghostty".to_owned()));
        let seen = files.first().unwrap().unwrap();
        assert_eq!(seen.count, VocabularyCount { words: 2, rules: 1 });
        assert!(files.text(seen.id).is_ok());
        files.drop_file(seen.id);
        assert!(files.text(seen.id).is_err());
        let next = files.first().unwrap().unwrap();
        assert_eq!(next.count, VocabularyCount { words: 1, rules: 0 });
    }

    #[test]
    fn an_unreadable_file_says_so_once_and_leaves_the_others() {
        let files = OpenedFiles::default();
        files.put(Ok("Sienzo".to_owned()));
        files.put(Err(AppError::other("unreadable")));
        assert!(files.first().is_err());
        assert!(files.first().unwrap().is_some());
    }
}
