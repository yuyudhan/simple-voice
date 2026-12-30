// FilePath: apps/mobile/src-tauri/src/state.rs
//! Process-wide state shared by every command.

use std::collections::HashMap;
use std::sync::{Mutex, MutexGuard, PoisonError};

use sv_domain::{AppError, AppResult};
use sv_storage::Db;

#[derive(Debug)]
pub(crate) struct AppState {
    /// A database that failed to open keeps its error so every screen reports the same message
    /// instead of the app refusing to start.
    db: Result<Db, AppError>,
    /// HTTPS for Groq; an error here is kept the same way.
    http: Result<reqwest::Client, AppError>,
    /// Voice model downloads in progress, with their fraction of 1.
    downloads: Mutex<HashMap<String, f32>>,
}

impl AppState {
    pub(crate) fn new(db: Result<Db, AppError>, http: Result<reqwest::Client, AppError>) -> Self {
        Self {
            db,
            http,
            downloads: Mutex::default(),
        }
    }

    pub(crate) fn db(&self) -> AppResult<&Db> {
        self.db.as_ref().map_err(Clone::clone)
    }

    pub(crate) fn http(&self) -> AppResult<&reqwest::Client> {
        self.http.as_ref().map_err(Clone::clone)
    }

    pub(crate) fn downloads(&self) -> MutexGuard<'_, HashMap<String, f32>> {
        self.downloads
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
    }

    /// Notes a download as started; false when that model is already downloading.
    pub(crate) fn start_download(&self, id: &str) -> bool {
        let mut downloads = self.downloads();
        if downloads.contains_key(id) {
            return false;
        }
        downloads.insert(id.to_owned(), 0.0);
        true
    }
}

pub(crate) fn now_ms() -> i64 {
    chrono::Utc::now().timestamp_millis()
}
