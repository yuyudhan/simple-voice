// FilePath: crates/sv-recommend/src/document.rs
//! The recommendations file. Its version must be one this app knows; each entry is then read on
//! its own, and one the app does not fully understand (an unknown action, field or value) is
//! skipped without losing the others. Older apps therefore keep working when the file grows.

use std::collections::BTreeSet;

use chrono::NaiveDate;
use semver::Version;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sv_domain::{AppError, AppResult};

use crate::action::Action;

pub const SCHEMA_VERSION: u64 = 1;
/// The copy the app ships with, used until a published one has been read.
const BUNDLED: &str = include_str!("../../../recommendations/v1.json");
/// Room for a card, not an article; `recommendations/v1.schema.json` states the same limits.
const MAX_TITLE_CHARS: usize = 80;
const MAX_TEXT_CHARS: usize = 300;
const MAX_ID_CHARS: usize = 64;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Platform {
    Macos,
    Linux,
    Ios,
    Android,
}

impl Platform {
    pub const ALL: &'static [Self] = &[Self::Macos, Self::Linux, Self::Ios, Self::Android];

    /// The platform this app was built for; `None` on one no recommendation can name.
    pub fn current() -> Option<Self> {
        if cfg!(target_os = "macos") {
            Some(Self::Macos)
        } else if cfg!(target_os = "linux") {
            Some(Self::Linux)
        } else if cfg!(target_os = "ios") {
            Some(Self::Ios)
        } else if cfg!(target_os = "android") {
            Some(Self::Android)
        } else {
            None
        }
    }
}

/// App versions, both ends included; an absent end is open.
#[derive(Debug, Clone, Default, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct VersionRange {
    pub min: Option<Version>,
    pub max: Option<Version>,
}

/// The dictation languages a user must have selected (registry tags such as `hi`, `hi-Latn`).
#[derive(Debug, Clone, Default, PartialEq, Eq, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Languages {
    /// At least one of these is selected; empty = any.
    pub includes: Vec<String>,
    /// Nothing but these is selected; empty = no limit.
    pub only: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Entry {
    /// Stable name; "Don't show again" remembers it, so a new suggestion needs a new one.
    pub id: String,
    pub title: String,
    pub text: String,
    /// The reason, with the measurement behind it.
    pub why: String,
    pub platforms: Vec<Platform>,
    #[serde(default)]
    pub app_version: VersionRange,
    #[serde(default)]
    pub languages: Languages,
    /// Only while one of these models transcribes dictations; empty = any.
    #[serde(default)]
    pub current_models: Vec<String>,
    #[serde(default)]
    pub min_memory_gb: Option<u32>,
    /// Higher comes first.
    pub priority: u8,
    /// First and last day it is shown, by the device's calendar.
    #[serde(default)]
    pub starts_on: Option<NaiveDate>,
    #[serde(default)]
    pub ends_on: Option<NaiveDate>,
    pub action: Action,
}

impl Entry {
    fn check(&self) -> Result<(), String> {
        let id_ok = (1..=MAX_ID_CHARS).contains(&self.id.len())
            && self
                .id
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-');
        if !id_ok {
            return Err("the id must be lower-case letters, digits and hyphens".to_owned());
        }
        for (name, text, limit) in [
            ("title", &self.title, MAX_TITLE_CHARS),
            ("text", &self.text, MAX_TEXT_CHARS),
            ("why", &self.why, MAX_TEXT_CHARS),
        ] {
            if text.trim().is_empty() || text.chars().count() > limit {
                return Err(format!("the {name} must be 1 to {limit} characters"));
            }
        }
        if self.platforms.is_empty() {
            return Err("no platform is named".to_owned());
        }
        self.action.check()
    }
}

/// A file that was read: the usable entries in file order, and why the others were skipped.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Document {
    pub entries: Vec<Entry>,
    pub skipped: Vec<String>,
}

impl Document {
    /// Fails only when the file as a whole is unusable: not JSON, another schema version, or no
    /// list of recommendations.
    pub fn parse(body: &[u8]) -> AppResult<Self> {
        let mut root: Value = serde_json::from_slice(body).map_err(|error| {
            AppError::other(format!("The recommendations file is not JSON: {error}"))
        })?;
        match root.get("schemaVersion").and_then(Value::as_u64) {
            Some(SCHEMA_VERSION) => {}
            Some(version) => {
                return Err(AppError::other(format!(
                "The recommendations file has version {version}; this app reads {SCHEMA_VERSION}"
            )))
            }
            None => {
                return Err(AppError::other(
                    "The recommendations file names no schema version",
                ))
            }
        }
        let Some(Value::Array(list)) = root.get_mut("recommendations").map(Value::take) else {
            return Err(AppError::other(
                "The recommendations file has no list of recommendations",
            ));
        };

        let mut document = Self::default();
        let mut ids = BTreeSet::new();
        for (index, value) in list.into_iter().enumerate() {
            let name = value
                .get("id")
                .and_then(Value::as_str)
                .map_or_else(|| format!("entry {}", index + 1), str::to_owned);
            let entry = serde_json::from_value::<Entry>(value)
                .map_err(|error| error.to_string())
                .and_then(|entry| entry.check().map(|()| entry))
                .and_then(|entry| {
                    if ids.insert(entry.id.clone()) {
                        Ok(entry)
                    } else {
                        Err("another entry has this id".to_owned())
                    }
                });
            match entry {
                Ok(entry) => document.entries.push(entry),
                Err(reason) => document.skipped.push(format!("{name}: {reason}")),
            }
        }
        Ok(document)
    }

    /// The copy shipped inside the app. A test keeps it valid, so the empty list is never used.
    pub(crate) fn bundled() -> Self {
        Self::parse(BUNDLED.as_bytes()).unwrap_or_default()
    }

    /// Every model an action names, once each: the ones the app must look up.
    pub fn models(&self) -> BTreeSet<&str> {
        self.entries
            .iter()
            .filter_map(|entry| entry.action.model())
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::action::{Page, SettingName, ALLOWED_LINK_HOSTS};
    use serde_json::json;
    use sv_domain::languages::language;
    use sv_domain::models::{DOWNLOADABLE_MODELS, LOCAL_TRANSCRIPTION_MODELS, SMART_SELECT};

    fn entry(id: &str, action: Value) -> Value {
        json!({
            "id": id, "title": "Title", "text": "Text", "why": "Why",
            "platforms": ["macos"], "priority": 10, "action": action
        })
    }

    fn file(entries: &[Value]) -> Vec<u8> {
        json!({ "schemaVersion": 1, "recommendations": entries })
            .to_string()
            .into_bytes()
    }

    #[test]
    fn one_bad_entry_does_not_lose_the_others() {
        let page = json!({ "type": "open_page", "page": "dictionary" });
        let mut extra = entry("extra-field", page.clone());
        extra["region"] = json!("in");
        let document = Document::parse(&file(&[
            entry("first", page.clone()),
            entry(
                "unknown-action",
                json!({ "type": "run_script", "script": "x" }),
            ),
            entry(
                "unknown-page",
                json!({ "type": "open_page", "page": "wallet" }),
            ),
            entry(
                "own-address",
                json!({ "type": "use_model", "model": "tinyasr", "url": "https://github.com/x" }),
            ),
            entry(
                "sends-audio",
                json!({
                    "type": "change_setting", "setting": "transcriptionProvider", "value": "groq"
                }),
            ),
            entry(
                "bad-link",
                json!({ "type": "open_link", "url": "https://example.com" }),
            ),
            extra,
            json!("not an entry"),
            entry("Bad Id", page.clone()),
            entry("first", page.clone()),
            entry("last", page),
        ]))
        .unwrap();
        let ids: Vec<_> = document.entries.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(ids, ["first", "last"]);
        assert_eq!(document.skipped.len(), 9, "{:?}", document.skipped);
    }

    #[test]
    fn an_unusable_file_is_an_error() {
        for (body, expected) in [
            (&b"{\"schemaVersion\": 1, \"recom"[..], "not JSON"),
            (b"<html>busy</html>", "not JSON"),
            (br#"{"schemaVersion":2,"recommendations":[]}"#, "version 2"),
            (
                br#"{"schemaVersion":"1","recommendations":[]}"#,
                "no schema",
            ),
            (br#"{"recommendations":[]}"#, "no schema version"),
            (br#"{"schemaVersion":1}"#, "no list"),
            (b"[]", "no schema version"),
        ] {
            let error = Document::parse(body).unwrap_err().to_string();
            assert!(error.contains(expected), "{error}");
        }
    }

    /// The published file, strictly: nothing in it may be skipped by the app of the same commit.
    #[test]
    fn the_published_file_is_fully_understood() {
        let document = Document::parse(BUNDLED.as_bytes()).unwrap();
        assert_eq!(document.skipped, Vec::<String>::new());
        assert!(BUNDLED.len() <= crate::fetch::MAX_BYTES);
        for entry in &document.entries {
            let id = &entry.id;
            match &entry.action {
                Action::UseModel { model } => assert!(
                    model == SMART_SELECT || LOCAL_TRANSCRIPTION_MODELS.contains(&model.as_str()),
                    "{id}: {model} is not a voice model"
                ),
                Action::DownloadModel { model } => assert!(
                    DOWNLOADABLE_MODELS.contains(&model.as_str()),
                    "{id}: {model} is not a downloadable model"
                ),
                Action::ChangeSetting { .. }
                | Action::OpenPage { .. }
                | Action::OpenLink { .. } => {}
            }
            for tag in entry.languages.includes.iter().chain(&entry.languages.only) {
                assert!(language(tag).is_some(), "{id}: {tag} is not a language");
            }
            for model in &entry.current_models {
                assert!(
                    LOCAL_TRANSCRIPTION_MODELS.contains(&model.as_str()),
                    "{id}: {model} is not a voice model"
                );
            }
            if let (Some(start), Some(end)) = (entry.starts_on, entry.ends_on) {
                assert!(start <= end, "{id} ends before it starts");
            }
        }
    }

    /// The JSON schema is what an editor and the CI check read; it must offer what the app takes.
    #[test]
    fn the_schema_lists_what_the_app_accepts() {
        let schema: Value =
            serde_json::from_str(include_str!("../../../recommendations/v1.schema.json")).unwrap();
        let definitions = &schema["definitions"];
        assert_eq!(definitions["platform"]["enum"], json!(Platform::ALL));
        assert_eq!(definitions["page"]["enum"], json!(Page::ALL));
        assert_eq!(definitions["setting"]["enum"], json!(SettingName::ALL));
        let link = definitions["link"]["pattern"].as_str().unwrap();
        for host in ALLOWED_LINK_HOSTS {
            assert!(link.contains(&host.replace('.', "\\.")), "{host} missing");
        }
        let entry = &definitions["recommendation"]["properties"];
        assert_eq!(entry["title"]["maxLength"], json!(MAX_TITLE_CHARS));
        assert_eq!(entry["text"]["maxLength"], json!(MAX_TEXT_CHARS));
        assert_eq!(entry["why"]["maxLength"], json!(MAX_TEXT_CHARS));
        assert_eq!(
            schema["properties"]["schemaVersion"]["const"],
            SCHEMA_VERSION
        );
    }
}
