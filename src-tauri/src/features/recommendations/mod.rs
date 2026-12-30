// FilePath: src-tauri/src/features/recommendations/mod.rs
//! Suggestions from the published recommendations file. `sv-recommend` reads, checks and matches
//! it; this slice fetches once a day, tells it about this computer, and runs an action when the
//! user presses its button (never by itself). Nothing here touches the dictation path.

mod apply;

use std::collections::BTreeMap;
use std::sync::Mutex;
use std::time::Duration;

use sv_domain::models::{
    DOWNLOADABLE_MODELS, GROQ_WHISPER, LOCAL_TRANSCRIPTION_MODELS, SMART_SELECT,
};
use sv_domain::{AppError, AppResult, ModelInfo, ModelStatus, Settings, TranscriptionProvider};
use sv_recommend::{Device, Document, ModelFact, Platform, Source, Store, Suggestion};
use tauri::{AppHandle, Manager, State};

use crate::events;
use crate::features::models;
use crate::platform::memory;
use crate::state::{lock, now_ms, AppState};

pub(crate) use apply::{download_failed, downloaded};

/// Leaves launch (engine start, model preload) alone before the first request.
const FIRST_FETCH_DELAY: Duration = Duration::from_secs(30);
/// How often the daily interval is checked against the wall clock; long sleeps stop while the
/// computer sleeps.
const TICK: Duration = Duration::from_secs(60 * 60);
/// Development builds may read the file from a server on this computer instead.
const DEV_URL: &str = "SIMPLE_VOICE_RECOMMENDATIONS_URL";

#[derive(Debug)]
pub(crate) struct Recommendations {
    /// `Err` when the data directory is unavailable; every command then reports why.
    store: AppResult<Mutex<Store>>,
    /// One request at a time.
    fetching: tokio::sync::Mutex<()>,
    pending: Mutex<Option<apply::PendingUse>>,
}

impl Recommendations {
    pub(crate) fn open() -> Self {
        Self {
            store: sv_storage::paths::recommendations_dir().map(|dir| Mutex::new(Store::open(dir))),
            fetching: tokio::sync::Mutex::new(()),
            pending: Mutex::new(None),
        }
    }

    fn store(&self) -> AppResult<&Mutex<Store>> {
        self.store.as_ref().map_err(Clone::clone)
    }
}

/// What to suggest now, best first; empty while recommendations are off.
#[tauri::command]
pub(crate) async fn list_recommendations(app: AppHandle) -> AppResult<Vec<Suggestion>> {
    current(&app).await
}

/// Runs the action of a suggestion that is shown right now. The window sends only its id, so
/// nothing but a checked entry of the file can be run.
#[tauri::command]
pub(crate) async fn apply_recommendation(app: AppHandle, id: String) -> AppResult<()> {
    let suggestion = current(&app)
        .await?
        .into_iter()
        .find(|suggestion| suggestion.id == id)
        .ok_or_else(|| AppError::invalid("This recommendation no longer applies"))?;
    apply::run(&app, suggestion.action).await
}

/// "Not now" hides a suggestion for a week, `forever` for good.
#[tauri::command]
pub(crate) async fn dismiss_recommendation(
    app: AppHandle,
    state: State<'_, Recommendations>,
    id: String,
    forever: bool,
) -> AppResult<()> {
    {
        let mut store = lock(state.store()?);
        if forever {
            store.dismiss(&id);
        } else {
            store.not_now(&id, now_ms());
        }
    }
    events::emit(&app, events::RECOMMENDATIONS_CHANGED, ());
    Ok(())
}

/// Reads the published file now ("Check now"), whenever it was last read.
#[tauri::command]
pub(crate) async fn check_recommendations(app: AppHandle) -> AppResult<()> {
    if !settings(&app).await?.show_recommendations {
        return Err(AppError::invalid("Recommendations are turned off"));
    }
    fetch(&app, |_| true).await
}

/// Reads the published file shortly after launch and then once a day, while the setting is on.
/// Without an answer (no network) the next hour tries again.
pub(crate) fn spawn_fetcher(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(FIRST_FETCH_DELAY).await;
        loop {
            // Unreadable settings may hide a user's "off", so they count as off.
            let enabled = settings(&app)
                .await
                .is_ok_and(|settings| settings.show_recommendations);
            if enabled {
                if let Err(error) = fetch(&app, |store| store.is_due(now_ms())).await {
                    tracing::info!(%error, "recommendations not updated");
                }
            }
            tokio::time::sleep(TICK).await;
        }
    });
}

async fn settings(app: &AppHandle) -> AppResult<Settings> {
    app.state::<AppState>().db()?.settings().await
}

async fn fetch(app: &AppHandle, wanted: impl Fn(&Store) -> bool) -> AppResult<()> {
    let state = app.state::<Recommendations>();
    let _one_at_a_time = state.fetching.lock().await;
    let store = state.store()?;
    let etag = {
        let store = lock(store);
        if !wanted(&store) {
            return Ok(());
        }
        store.etag()
    };
    let reply = Source::new(file_url())?.fetch(etag.as_deref()).await?;
    let changed = lock(store).receive(reply, now_ms())?;
    tracing::info!(changed, "recommendations read");
    if changed {
        events::emit(app, events::RECOMMENDATIONS_CHANGED, ());
    }
    Ok(())
}

fn file_url() -> String {
    if cfg!(debug_assertions) {
        if let Ok(url) = std::env::var(DEV_URL) {
            return url;
        }
    }
    sv_recommend::published_url()
}

async fn current(app: &AppHandle) -> AppResult<Vec<Suggestion>> {
    let settings = settings(app).await?;
    if !settings.show_recommendations {
        return Ok(Vec::new());
    }
    let state = app.state::<Recommendations>();
    let store = state.store()?;
    let document = lock(store).document();
    let Some(device) = device(app, &settings, &document).await? else {
        return Ok(Vec::new());
    };
    let store = lock(store);
    let now = now_ms();
    Ok(sv_recommend::suggestions(&document, &device, |id| {
        store.is_hidden(id, now)
    }))
}

/// This computer as the matching rules see it; `None` on a platform no entry can name.
async fn device(
    app: &AppHandle,
    settings: &Settings,
    document: &Document,
) -> AppResult<Option<Device>> {
    let Some(platform) = Platform::current() else {
        return Ok(None);
    };
    let state = app.state::<AppState>();
    let mut facts = BTreeMap::new();
    for id in document.models() {
        if let Some(fact) = model_fact(&state, settings, id).await {
            facts.insert(id.to_owned(), fact);
        }
    }
    let (chosen_model, running_model) = match settings.transcription_provider {
        TranscriptionProvider::Groq => (GROQ_WHISPER.to_owned(), GROQ_WHISPER.to_owned()),
        TranscriptionProvider::Local if settings.transcription_model == SMART_SELECT => (
            SMART_SELECT.to_owned(),
            models::current_plan(&state, settings).await.local,
        ),
        TranscriptionProvider::Local => (
            settings.transcription_model.clone(),
            settings.transcription_model.clone(),
        ),
    };
    let fields = serde_json::to_value(settings).map_err(AppError::other)?;
    Ok(Some(Device {
        platform,
        app_version: app.package_info().version.clone(),
        memory_bytes: memory::installed_bytes().await,
        today: chrono::Local::now().date_naive(),
        languages: settings.languages.clone(),
        chosen_model,
        running_model,
        settings: fields.as_object().cloned().unwrap_or_default(),
        models: facts,
    }))
}

/// `None` for an id outside the app's own catalogue.
async fn model_fact(state: &AppState, settings: &Settings, id: &str) -> Option<ModelFact> {
    if id == SMART_SELECT {
        return Some(ModelFact {
            name: sv_domain::models::display_name(id),
            voice: true,
            downloadable: false,
            size_mb: None,
            status: ModelStatus::Ready,
            progress: None,
        });
    }
    if !models::in_catalog(id) {
        return None;
    }
    let ModelInfo {
        name,
        size_mb,
        status,
        progress,
        ..
    } = models::model_status(state, settings, id).await;
    Some(ModelFact {
        name,
        voice: LOCAL_TRANSCRIPTION_MODELS.contains(&id),
        downloadable: DOWNLOADABLE_MODELS.contains(&id),
        size_mb,
        status,
        progress,
    })
}
