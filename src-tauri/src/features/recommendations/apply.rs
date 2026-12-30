// FilePath: src-tauri/src/features/recommendations/apply.rs
//! Runs a recommendation's action after its button was pressed. A voice model that is not on
//! disk yet is downloaded first, and dictation switches to it only once it is ready.

use sv_domain::{AppError, AppResult, ModelStatus, Settings, SettingsPatch, TranscriptionProvider};
use sv_recommend::{allowed_link, Action};
use tauri::{AppHandle, Manager};
use tauri_plugin_opener::OpenerExt;

use super::Recommendations;
use crate::features::{models, settings};
use crate::state::{lock, AppState};

/// A voice model to switch to when its download ends.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct PendingUse {
    model: String,
    /// What transcribed when the button was pressed. A different choice made since then wins.
    instead_of: (TranscriptionProvider, String),
}

impl PendingUse {
    fn new(model: String, settings: &Settings) -> Self {
        Self {
            model,
            instead_of: chosen(settings),
        }
    }

    fn still_wanted(&self, settings: &Settings) -> bool {
        self.instead_of == chosen(settings)
    }
}

fn chosen(settings: &Settings) -> (TranscriptionProvider, String) {
    (
        settings.transcription_provider,
        settings.transcription_model.clone(),
    )
}

pub(super) async fn run(app: &AppHandle, action: Action) -> AppResult<()> {
    match action {
        Action::UseModel { model } => use_model(app, model).await,
        Action::DownloadModel { model } => {
            let settings = super::settings(app).await?;
            models::start_download(app, model, &settings)
        }
        Action::ChangeSetting { setting, value } => {
            let patch = setting
                .patch(&value)
                .ok_or_else(|| AppError::invalid("This setting can't be changed that way"))?;
            settings::save(app, patch).await.map(|_| ())
        }
        Action::OpenLink { url } => {
            let url = allowed_link(&url).map_err(AppError::InvalidInput)?;
            app.opener()
                .open_url(url.as_str(), None::<&str>)
                .map_err(|error| AppError::other(format!("Could not open {url}: {error}")))
        }
        Action::OpenPage { .. } => Err(AppError::invalid("The window opens its own pages")),
    }
}

async fn use_model(app: &AppHandle, model: String) -> AppResult<()> {
    let settings = super::settings(app).await?;
    let ready = model == sv_domain::models::SMART_SELECT
        || models::is_ready(&app.state::<AppState>(), &settings, &model).await;
    if ready {
        return switch_to(app, model).await;
    }
    let state = app.state::<Recommendations>();
    // Set first: a small download may end before this function does.
    *lock(&state.pending) = Some(PendingUse::new(model.clone(), &settings));
    let status = models::model_status(&app.state::<AppState>(), &settings, &model)
        .await
        .status;
    if status == ModelStatus::Downloading {
        return Ok(());
    }
    models::start_download(app, model, &settings).inspect_err(|_| *lock(&state.pending) = None)
}

async fn switch_to(app: &AppHandle, model: String) -> AppResult<()> {
    let patch = SettingsPatch {
        transcription_model: Some(model),
        transcription_provider: Some(TranscriptionProvider::Local),
        ..SettingsPatch::default()
    };
    settings::save(app, patch).await.map(|_| ())
}

/// Takes the pending switch when it waits for `model`.
fn take_pending(app: &AppHandle, model: &str) -> Option<PendingUse> {
    lock(&app.state::<Recommendations>().pending).take_if(|pending| pending.model == model)
}

/// A download ended well: finishes a "Use" the user pressed for this model.
pub(crate) async fn downloaded(app: &AppHandle, model: &str) {
    let Some(pending) = take_pending(app, model) else {
        return;
    };
    let result = match super::settings(app).await {
        Ok(settings) if pending.still_wanted(&settings) => switch_to(app, pending.model).await,
        Ok(_) => Ok(()),
        Err(error) => Err(error),
    };
    if let Err(error) = result {
        tracing::warn!(%error, model, "could not switch to the recommended model");
    }
}

pub(crate) fn download_failed(app: &AppHandle, model: &str) {
    take_pending(app, model);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_choice_made_during_the_download_wins() {
        let before = Settings::default();
        let pending = PendingUse::new("tinyasr".to_owned(), &before);
        assert!(pending.still_wanted(&before));
        // Other settings may change meanwhile.
        assert!(pending.still_wanted(&Settings {
            numerals: !before.numerals,
            ..before.clone()
        }));
        assert!(!pending.still_wanted(&Settings {
            transcription_model: "apple-speech".to_owned(),
            ..before.clone()
        }));
        assert!(!pending.still_wanted(&Settings {
            transcription_provider: TranscriptionProvider::Groq,
            ..before
        }));
    }
}
