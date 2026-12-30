// FilePath: crates/sv-recommend/src/matching.rs
//! Picks the entries that fit this device and still have something to offer. Everything the
//! choice needs is passed in by the app and stays on the device.

use std::collections::BTreeMap;

use chrono::NaiveDate;
use semver::Version;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use sv_domain::ModelStatus;

use crate::action::Action;
use crate::document::{Document, Entry, Platform};

/// A short list stays a quiet card; the rest wait until one of these is done or dismissed.
pub const MAX_SHOWN: usize = 3;
const GIB: u64 = 1024 * 1024 * 1024;

/// A model of the app's own catalogue, with its state on this device.
#[derive(Debug, Clone, PartialEq)]
pub struct ModelFact {
    pub name: String,
    /// It can transcribe dictations.
    pub voice: bool,
    pub downloadable: bool,
    pub size_mb: Option<u32>,
    pub status: ModelStatus,
    /// 0.0..=1.0 while downloading.
    pub progress: Option<f32>,
}

/// What an entry's conditions are checked against.
#[derive(Debug, Clone)]
pub struct Device {
    pub platform: Platform,
    pub app_version: Version,
    /// `None` when unknown; an entry that asks for a minimum is then not shown.
    pub memory_bytes: Option<u64>,
    /// By the device's own calendar.
    pub today: NaiveDate,
    /// Selected dictation languages.
    pub languages: Vec<String>,
    /// The voice model the user chose (or an id for a cloud or automatic choice).
    pub chosen_model: String,
    /// The model that choice runs right now.
    pub running_model: String,
    /// The app's settings by wire name; a setting missing here is never offered.
    pub settings: Map<String, Value>,
    /// The app's catalogue, at least for [`Document::models`]; a missing id is unknown.
    pub models: BTreeMap<String, ModelFact>,
}

/// One suggestion as the app shows it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Suggestion {
    pub id: String,
    pub title: String,
    pub text: String,
    pub why: String,
    /// The label of the one button, written by the app rather than the file.
    pub button: String,
    pub action: Action,
    /// Download fraction while the action's model is on its way.
    pub progress: Option<f32>,
}

/// The entries to show now, best first, at most [`MAX_SHOWN`]. `hidden` names the ids the user
/// put away.
pub fn suggestions(
    document: &Document,
    device: &Device,
    hidden: impl Fn(&str) -> bool,
) -> Vec<Suggestion> {
    let mut entries: Vec<&Entry> = document
        .entries
        .iter()
        .filter(|entry| fits(entry, device) && !hidden(&entry.id))
        .collect();
    // Stable: equal priorities keep the file's order.
    entries.sort_by_key(|entry| std::cmp::Reverse(entry.priority));
    entries
        .into_iter()
        .filter_map(|entry| offer(entry, device))
        .take(MAX_SHOWN)
        .collect()
}

fn fits(entry: &Entry, device: &Device) -> bool {
    let version = &entry.app_version;
    let languages = &entry.languages;
    entry.platforms.contains(&device.platform)
        && version
            .min
            .as_ref()
            .is_none_or(|min| device.app_version >= *min)
        && version
            .max
            .as_ref()
            .is_none_or(|max| device.app_version <= *max)
        && entry.starts_on.is_none_or(|day| device.today >= day)
        && entry.ends_on.is_none_or(|day| device.today <= day)
        && (languages.includes.is_empty()
            || device
                .languages
                .iter()
                .any(|tag| languages.includes.contains(tag)))
        && (languages.only.is_empty()
            || device
                .languages
                .iter()
                .all(|tag| languages.only.contains(tag)))
        && (entry.current_models.is_empty() || entry.current_models.contains(&device.running_model))
        && entry.min_memory_gb.is_none_or(|gb| has_memory(device, gb))
}

/// Linux reports a little less than the installed memory, so 5% short still counts.
fn has_memory(device: &Device, gb: u32) -> bool {
    device
        .memory_bytes
        .is_some_and(|bytes| bytes / 100 * 105 >= u64::from(gb) * GIB)
}

/// The suggestion for an entry that fits, or `None` when its action is impossible here or
/// already done.
fn offer(entry: &Entry, device: &Device) -> Option<Suggestion> {
    let mut progress = None;
    let button = match &entry.action {
        Action::UseModel { model } => {
            let fact = device.models.get(model).filter(|fact| fact.voice)?;
            if device.chosen_model == *model || device.running_model == *model {
                return None;
            }
            progress = fact.progress;
            match fact.status {
                ModelStatus::Unsupported => return None,
                ModelStatus::Ready | ModelStatus::Downloading => format!("Use {}", fact.name),
                ModelStatus::NotDownloaded => {
                    format!("Download and use {}{}", fact.name, size(fact))
                }
            }
        }
        Action::DownloadModel { model } => {
            let fact = device.models.get(model).filter(|fact| fact.downloadable)?;
            progress = fact.progress;
            match fact.status {
                ModelStatus::Unsupported | ModelStatus::Ready => return None,
                ModelStatus::NotDownloaded | ModelStatus::Downloading => {
                    format!("Download {}{}", fact.name, size(fact))
                }
            }
        }
        Action::ChangeSetting { setting, value } => {
            if device.settings.get(setting.key())? == value {
                return None;
            }
            setting.button(value)
        }
        Action::OpenPage { page } => page.button().to_owned(),
        Action::OpenLink { url } => {
            let url = crate::action::allowed_link(url).ok()?;
            format!("Open {}", url.host_str()?)
        }
    };
    Some(Suggestion {
        id: entry.id.clone(),
        title: entry.title.clone(),
        text: entry.text.clone(),
        why: entry.why.clone(),
        button,
        action: entry.action.clone(),
        progress,
    })
}

fn size(fact: &ModelFact) -> String {
    match fact.size_mb {
        Some(mb) if mb >= 1000 => format!(" ({:.1} GB)", f64::from(mb) / 1000.0),
        Some(mb) => format!(" ({mb} MB)"),
        None => String::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use sv_domain::Settings;

    fn fact(status: ModelStatus) -> ModelFact {
        ModelFact {
            name: "TinyASR".to_owned(),
            voice: true,
            downloadable: true,
            size_mb: Some(70),
            status,
            progress: None,
        }
    }

    fn device() -> Device {
        let settings = serde_json::to_value(Settings::default()).unwrap();
        Device {
            platform: Platform::Macos,
            app_version: Version::new(0, 6, 0),
            memory_bytes: Some(16 * GIB),
            today: NaiveDate::from_ymd_opt(2027, 1, 15).unwrap(),
            languages: vec!["hi".to_owned()],
            chosen_model: "parakeet-tdt-v3".to_owned(),
            running_model: "parakeet-tdt-v3".to_owned(),
            settings: settings.as_object().unwrap().clone(),
            models: BTreeMap::from([("tinyasr".to_owned(), fact(ModelStatus::NotDownloaded))]),
        }
    }

    /// One entry with `changes` applied over a minimal valid one.
    fn document(changes: &Value) -> Document {
        documents(std::slice::from_ref(changes))
    }

    fn documents(changes: &[Value]) -> Document {
        let entries: Vec<Value> = changes
            .iter()
            .enumerate()
            .map(|(index, changes)| {
                let mut entry = json!({
                    "id": format!("entry-{index}"), "title": "Title", "text": "Text",
                    "why": "Why", "platforms": ["macos", "ios"], "priority": 10,
                    "action": { "type": "use_model", "model": "tinyasr" }
                });
                for (key, value) in changes.as_object().unwrap() {
                    entry[key] = value.clone();
                }
                entry
            })
            .collect();
        let body = json!({ "schemaVersion": 1, "recommendations": entries }).to_string();
        let document = Document::parse(body.as_bytes()).unwrap();
        assert_eq!(document.skipped, Vec::<String>::new());
        document
    }

    fn shown(changes: &Value, device: &Device) -> bool {
        !suggestions(&document(changes), device, |_| false).is_empty()
    }

    #[test]
    fn every_condition_must_hold() {
        let device = device();
        for (changes, expected) in [
            (json!({}), true),
            (json!({ "platforms": ["android", "linux"] }), false),
            (
                json!({ "appVersion": { "min": "0.6.0", "max": "0.6.0" } }),
                true,
            ),
            (json!({ "appVersion": { "min": "0.6.1" } }), false),
            (json!({ "appVersion": { "max": "0.5.9" } }), false),
            (json!({ "languages": { "includes": ["hi", "mr"] } }), true),
            (json!({ "languages": { "includes": ["en"] } }), false),
            (json!({ "languages": { "only": ["hi", "mr"] } }), true),
            (json!({ "languages": { "only": ["en"] } }), false),
            (json!({ "currentModels": ["parakeet-tdt-v3"] }), true),
            (json!({ "currentModels": ["apple-speech"] }), false),
            (json!({ "minMemoryGb": 16 }), true),
            (json!({ "minMemoryGb": 24 }), false),
        ] {
            assert_eq!(shown(&changes, &device), expected, "{changes}");
        }
    }

    #[test]
    fn a_second_language_breaks_only_but_not_includes() {
        let mut device = device();
        device.languages = vec!["en".to_owned(), "hi".to_owned()];
        assert!(!shown(&json!({ "languages": { "only": ["hi"] } }), &device));
        assert!(shown(
            &json!({ "languages": { "includes": ["hi"] } }),
            &device
        ));
    }

    #[test]
    fn dates_include_their_first_and_last_day() {
        let device = device();
        for (changes, expected) in [
            (
                json!({ "startsOn": "2027-01-15", "endsOn": "2027-01-15" }),
                true,
            ),
            (json!({ "startsOn": "2027-01-16" }), false),
            (json!({ "endsOn": "2027-01-14" }), false),
        ] {
            assert_eq!(shown(&changes, &device), expected, "{changes}");
        }
    }

    #[test]
    fn unknown_memory_hides_only_entries_that_ask_for_it() {
        let mut device = device();
        device.memory_bytes = None;
        assert!(!shown(&json!({ "minMemoryGb": 1 }), &device));
        assert!(shown(&json!({}), &device));
        // A 32 GB Linux machine reports about 31.2 GiB.
        device.memory_bytes = Some(GIB * 312 / 10);
        assert!(shown(&json!({ "minMemoryGb": 32 }), &device));
    }

    #[test]
    fn a_model_the_app_does_not_have_is_never_offered() {
        for kind in ["use_model", "download_model"] {
            let action = json!({ "action": { "type": kind, "model": "someone-elses-model" } });
            assert!(!shown(&action, &device()), "{kind}");
        }
    }

    #[test]
    fn model_actions_follow_the_models_state() {
        let button = |kind: &str, fact: ModelFact| {
            let mut device = device();
            device.models.insert("tinyasr".to_owned(), fact);
            let action = json!({ "action": { "type": kind, "model": "tinyasr" } });
            suggestions(&document(&action), &device, |_| false)
                .pop()
                .map(|suggestion| suggestion.button)
        };
        let label = |text: &str| Some(text.to_owned());
        assert_eq!(
            button("use_model", fact(ModelStatus::NotDownloaded)),
            label("Download and use TinyASR (70 MB)")
        );
        assert_eq!(
            button("use_model", fact(ModelStatus::Ready)),
            label("Use TinyASR")
        );
        assert_eq!(button("use_model", fact(ModelStatus::Unsupported)), None);
        assert_eq!(
            button("download_model", fact(ModelStatus::NotDownloaded)),
            label("Download TinyASR (70 MB)")
        );
        assert_eq!(button("download_model", fact(ModelStatus::Ready)), None);
        // A language model can't transcribe, whatever the file says.
        let mut language_model = fact(ModelStatus::Ready);
        language_model.voice = false;
        assert_eq!(button("use_model", language_model), None);
    }

    #[test]
    fn a_suggestion_goes_away_once_it_is_followed() {
        let mut device = device();
        let numerals = json!({
            "action": { "type": "change_setting", "setting": "numerals", "value": false }
        });
        assert!(shown(&numerals, &device));
        device.settings.insert("numerals".to_owned(), json!(false));
        assert!(!shown(&numerals, &device));
        // An app without the setting is not offered it.
        device.settings.remove("numerals");
        assert!(!shown(&numerals, &device));

        assert!(shown(&json!({}), &device));
        device.running_model = "tinyasr".to_owned();
        assert!(!shown(&json!({}), &device));
    }

    #[test]
    fn the_highest_priorities_are_shown_and_hidden_ones_make_room() {
        let document = documents(&[
            json!({ "priority": 1 }),
            json!({ "priority": 5 }),
            json!({ "priority": 9 }),
            json!({ "priority": 5 }),
        ]);
        let ids = |hidden: &str| -> Vec<String> {
            suggestions(&document, &device(), |id| id == hidden)
                .into_iter()
                .map(|suggestion| suggestion.id)
                .collect()
        };
        assert_eq!(ids(""), ["entry-2", "entry-1", "entry-3"]);
        assert_eq!(ids("entry-2"), ["entry-1", "entry-3", "entry-0"]);
    }
}
