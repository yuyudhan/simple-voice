// FilePath: crates/sv-recommend/src/action.rs
//! The fixed list of things a recommendation may offer. Anything else in the file is refused
//! when it is read, so an entry can never bring a new ability, address or value with it.

use reqwest::Url;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use sv_domain::SettingsPatch;

/// The hosts `open_link` may lead to: the project's repository and its site.
pub const ALLOWED_LINK_HOSTS: &[&str] = &["github.com", "yuyudhan.github.io"];

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Action {
    /// Transcribe dictations with this voice model, downloading it first when needed.
    UseModel {
        model: String,
    },
    /// Download this model without switching to it.
    DownloadModel {
        model: String,
    },
    ChangeSetting {
        setting: SettingName,
        value: Value,
    },
    /// Show a page of the app; the app's window does this itself.
    OpenPage {
        page: Page,
    },
    OpenLink {
        url: String,
    },
}

impl Action {
    /// The model the action is about.
    pub fn model(&self) -> Option<&str> {
        match self {
            Self::UseModel { model } | Self::DownloadModel { model } => Some(model),
            Self::ChangeSetting { .. } | Self::OpenPage { .. } | Self::OpenLink { .. } => None,
        }
    }

    /// Why the action can't be offered by any app, whatever the device.
    pub(crate) fn check(&self) -> Result<(), String> {
        match self {
            Self::UseModel { .. } | Self::DownloadModel { .. } | Self::OpenPage { .. } => Ok(()),
            Self::ChangeSetting { setting, value } => setting
                .patch(value)
                .map(|_| ())
                .ok_or_else(|| format!("{} can't be set to {value}", setting.key())),
            Self::OpenLink { url } => allowed_link(url).map(|_| ()),
        }
    }
}

/// The parsed address of an `open_link` action. Open this, not the text in the file: a browser
/// may read an odd spelling differently from the check.
pub fn allowed_link(text: &str) -> Result<Url, String> {
    let url = Url::parse(text).map_err(|error| format!("“{text}” is not a link: {error}"))?;
    let host_allowed = url
        .host_str()
        .is_some_and(|host| ALLOWED_LINK_HOSTS.contains(&host));
    let plain = url.username().is_empty() && url.password().is_none() && url.port().is_none();
    if url.scheme() == "https" && host_allowed && plain {
        Ok(url)
    } else {
        Err(format!("“{text}” is not an https link on an allowed host"))
    }
}

/// Settings a recommendation may offer to change. None of them sends anything off the device,
/// lets the app read more, or touches shortcuts and storage; those stay out of this list.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SettingName {
    Style,
    Numerals,
    SmartRetry,
    LiveTranscript,
    BoosterAutoDownload,
    MuteWhileRecording,
    Sounds,
    ShowBarAlways,
    RestoreClipboard,
}

impl SettingName {
    pub const ALL: &'static [Self] = &[
        Self::Style,
        Self::Numerals,
        Self::SmartRetry,
        Self::LiveTranscript,
        Self::BoosterAutoDownload,
        Self::MuteWhileRecording,
        Self::Sounds,
        Self::ShowBarAlways,
        Self::RestoreClipboard,
    ];

    /// The setting's name in `Settings`, on the wire and in the file.
    pub fn key(self) -> &'static str {
        match self {
            Self::Style => "style",
            Self::Numerals => "numerals",
            Self::SmartRetry => "smartRetry",
            Self::LiveTranscript => "liveTranscript",
            Self::BoosterAutoDownload => "boosterAutoDownload",
            Self::MuteWhileRecording => "muteWhileRecording",
            Self::Sounds => "sounds",
            Self::ShowBarAlways => "showBarAlways",
            Self::RestoreClipboard => "restoreClipboard",
        }
    }

    /// The change as a settings update; `None` when the setting does not take this value.
    pub fn patch(self, value: &Value) -> Option<SettingsPatch> {
        if value.is_null() {
            return None;
        }
        let fields = Map::from_iter([(self.key().to_owned(), value.clone())]);
        serde_json::from_value(Value::Object(fields)).ok()
    }

    /// The button for changing the setting to `value`.
    pub(crate) fn button(self, value: &Value) -> String {
        let what = match self {
            Self::Style => {
                return format!("Use the {} style", value.as_str().unwrap_or_default());
            }
            Self::Numerals => "numerals",
            Self::SmartRetry => "the second check",
            Self::LiveTranscript => "live transcript",
            Self::BoosterAutoDownload => "automatic Dictionary names",
            Self::MuteWhileRecording => "mute while recording",
            Self::Sounds => "sounds",
            Self::ShowBarAlways => "the always-visible bar",
            Self::RestoreClipboard => "clipboard restore",
        };
        let verb = if value.as_bool() == Some(false) {
            "off"
        } else {
            "on"
        };
        format!("Turn {verb} {what}")
    }
}

/// The app's pages, named as the UI's router names them.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Page {
    Home,
    Insights,
    Dictionary,
    Snippets,
    Style,
    Meetings,
    Dictation,
    Transcription,
    Formatting,
    App,
    Privacy,
}

impl Page {
    pub const ALL: &'static [Self] = &[
        Self::Home,
        Self::Insights,
        Self::Dictionary,
        Self::Snippets,
        Self::Style,
        Self::Meetings,
        Self::Dictation,
        Self::Transcription,
        Self::Formatting,
        Self::App,
        Self::Privacy,
    ];

    pub(crate) fn button(self) -> &'static str {
        match self {
            Self::Home => "Open History",
            Self::Insights => "Open Insights",
            Self::Dictionary => "Open Dictionary",
            Self::Snippets => "Open Snippets",
            Self::Style => "Open Style",
            Self::Meetings => "Open Meetings",
            Self::Dictation => "Open Dictation settings",
            Self::Transcription => "Open Transcription settings",
            Self::Formatting => "Open Formatting settings",
            Self::App => "Open App settings",
            Self::Privacy => "Open Privacy settings",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use sv_domain::Settings;

    #[test]
    fn links_stay_on_the_allowed_hosts() {
        for good in [
            "https://github.com/yuyudhan/simple-voice/releases",
            "https://yuyudhan.github.io/simple-voice/",
        ] {
            assert!(allowed_link(good).is_ok(), "{good} refused");
        }
        for bad in [
            "http://github.com/yuyudhan/simple-voice",
            "https://example.com/",
            "https://github.com.example.com/",
            "https://github.com@example.com/",
            "https://user@github.com/",
            "https://github.com:8443/",
            "https://example.com\\@github.com/",
            "javascript:alert(1)",
            "file:///etc/passwd",
            "github.com",
            "",
        ] {
            assert!(allowed_link(bad).is_err(), "{bad} accepted");
        }
    }

    #[test]
    fn a_setting_takes_only_values_of_its_own_kind() {
        assert!(SettingName::Numerals.patch(&json!(true)).is_some());
        assert!(SettingName::Style.patch(&json!("casual")).is_some());
        for (setting, value) in [
            (SettingName::Numerals, json!("yes")),
            (SettingName::Numerals, json!(null)),
            (SettingName::Style, json!("shouting")),
            (SettingName::Style, json!(true)),
        ] {
            assert!(setting.patch(&value).is_none(), "{setting:?} took {value}");
        }
    }

    /// A key that drifted from `Settings` would make every recommendation for it vanish.
    #[test]
    fn every_setting_exists_and_its_patch_changes_it() {
        let defaults = serde_json::to_value(Settings::default()).unwrap();
        for setting in SettingName::ALL {
            let current = &defaults[setting.key()];
            assert!(!current.is_null(), "{setting:?} is not a setting");
            let patch = setting.patch(current).unwrap();
            assert_ne!(
                patch,
                SettingsPatch::default(),
                "{setting:?} patches nothing"
            );
            assert_eq!(json!(setting), json!(setting.key()));
        }
    }
}
