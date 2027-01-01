// FilePath: apps/mobile/src-tauri/src/lib.rs
//! Simple Voice for iPhone and Android: the app screens (history, dictionary, insights,
//! settings) over the shared crates. Dictation happens in the keyboards; the app retries
//! failed dictations, holds the Groq key and downloads voice models.
#![forbid(unsafe_code)]

mod events;
mod features;
mod state;

use sv_storage::Db;
use tauri::{AppHandle, Manager, RunEvent};

use crate::state::AppState;

// Nothing here calls sv-ffi; naming it makes the linker keep the keyboard's JNI exports.
#[cfg(target_os = "android")]
use sv_ffi as _;

/// Builds and runs the app; returns when the system ends it.
#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    init_tracing();
    let result = tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        .plugin(tauri_plugin_clipboard_manager::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_sv_native::init())
        // Before setup: iOS can hand a file over while the app starts.
        .manage(features::dictionary::opened::OpenedFiles::default())
        .setup(|app| {
            setup(app.handle());
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            features::settings::get_settings,
            features::settings::update_settings,
            features::settings::groq_key_status,
            features::settings::save_groq_api_key,
            features::settings::remove_groq_api_key,
            features::settings::list_known_apps,
            features::settings::list_languages,
            features::history::list_history,
            features::history::delete_history,
            features::history::retry_history,
            features::history::copy_text,
            features::dictionary::list_dictionary,
            features::dictionary::add_dictionary_entry,
            features::dictionary::update_dictionary_entry,
            features::dictionary::delete_dictionary_entry,
            features::dictionary::import_vocabulary,
            features::dictionary::export_vocabulary,
            features::dictionary::opened::opened_vocabulary,
            features::dictionary::opened::import_opened_vocabulary,
            features::dictionary::opened::dismiss_opened_vocabulary,
            features::dictionary::list_vocabulary_packs,
            features::insights::get_insights,
            features::insights::get_model_insights,
            features::models::list_models,
            features::models::voice_status,
            features::models::download_model,
            features::models::delete_model,
            features::session::get_ready_session,
            features::session::end_ready_session,
            features::setup::get_keyboard_setup,
            features::setup::open_keyboard_settings,
            features::setup::choose_keyboard,
            features::setup::request_microphone,
            features::setup::take_keyboard_request,
            features::setup::return_to_keyboard,
        ])
        .build(tauri::generate_context!());
    match result {
        Ok(app) => app.run(on_event),
        Err(error) => tracing::error!(%error, "the app could not start"),
    }
}

fn on_event(_app: &AppHandle, _event: RunEvent) {
    #[cfg(target_os = "ios")]
    if let RunEvent::Opened { urls } = _event {
        features::dictionary::opened::receive(_app, urls);
    }
}

fn init_tracing() {
    let filter = tracing_subscriber::EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info"));
    if let Err(error) = tracing_subscriber::fmt().with_env_filter(filter).try_init() {
        tracing::debug!(%error, "tracing already initialised");
    }
}

/// Opens the database in the app's private data directory. A database that fails to open
/// keeps its error in the state, so every screen reports it instead of the app not starting.
fn setup(app: &AppHandle) {
    let db = match app.path().app_data_dir() {
        Ok(dir) => tauri::async_runtime::block_on(Db::open_at(&dir)),
        Err(error) => Err(sv_domain::AppError::io(error)),
    };
    if let Err(error) = &db {
        tracing::error!(%error, "could not open the database");
    }
    app.manage(AppState::new(db, sv_mobile::http_client()));
    features::session::listen(app);
}
