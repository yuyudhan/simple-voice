// FilePath: crates/sv-mobile/src/status.rs
//! What the keyboard's top bar says before speaking: the model a dictation would use, or why
//! it cannot start (MB-3).

use serde::Serialize;
use sv_domain::models::model_name;
use sv_domain::KeyboardStyle;
use sv_storage::Db;
use sv_text::EDIT_MAX_CHARS;

use crate::pipeline::groq_key;
use crate::voice::{choose, Blocked, PhoneSpeech, Voice};

const UNREADABLE: &str = "Simple Voice can't read its settings";

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct KeyboardStatus {
    pub line: String,
    /// Whether the mic can start a dictation now.
    pub ready: bool,
    /// Dictating needs a step in the app first (a Groq key, a voice model): the mic opens it.
    pub needs_key: bool,
    /// The watchdog: a recording stops and is transcribed after this long (D-13).
    pub max_seconds: u32,
    /// The longest selection edit mode accepts, so the keyboard can refuse before recording.
    pub edit_max_chars: usize,
    /// Android: the full keyboard or the compact bar (MB-12).
    pub keyboard_style: KeyboardStyle,
    /// iPhone: the voice bar offers the full keyboard (MB-12).
    pub full_keyboard: bool,
    /// The keyboard's "Haptic feedback" switch (MB-20).
    pub keyboard_haptics: bool,
    /// iPhone: the voice model whose words may show while they are spoken; `None` when Live
    /// transcript is off (LT-1).
    pub live_model: Option<String>,
}

pub async fn keyboard_status(db: &Db, phone: &impl PhoneSpeech) -> KeyboardStatus {
    let settings = match db.settings().await {
        Ok(settings) => settings,
        Err(error) => {
            tracing::warn!(%error, "keyboard could not read settings");
            return KeyboardStatus {
                line: UNREADABLE.to_owned(),
                ready: false,
                needs_key: false,
                max_seconds: 0,
                edit_max_chars: EDIT_MAX_CHARS,
                keyboard_style: KeyboardStyle::default(),
                full_keyboard: true,
                keyboard_haptics: true,
                live_model: None,
            };
        }
    };
    let has_key = groq_key(db).await.ok().flatten().is_some();
    let voice = choose(&settings, has_key, &phone.reach(&settings).await);
    let ready = voice.is_ok();
    let live_model = voice
        .as_ref()
        .ok()
        .filter(|_| settings.live_transcript)
        .map(|voice| voice.model().to_owned());
    let (line, needs_key) = match voice {
        Ok(voice) => {
            let model = model_name(voice.model()).unwrap_or(voice.model());
            let place = match voice {
                Voice::Groq => "online",
                Voice::Phone(_) => "on this phone",
            };
            (format!("{model} · {place}"), false)
        }
        Err(Blocked { line, needs_app }) => (line, needs_app),
    };
    KeyboardStatus {
        line,
        ready,
        needs_key,
        max_seconds: settings.max_recording_seconds,
        edit_max_chars: EDIT_MAX_CHARS,
        keyboard_style: settings.keyboard_style,
        full_keyboard: settings.full_keyboard,
        keyboard_haptics: settings.keyboard_haptics,
        live_model,
    }
}

#[cfg(test)]
mod tests {
    use sv_domain::{AppError, AppResult, Settings};

    use super::*;
    use crate::voice::{PhoneRequest, PhoneTranscript, Reach};

    #[tokio::test]
    async fn the_line_names_the_model_and_where_it_runs() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();

        let blocked = keyboard_status(&db, &reach(true, false)).await;
        assert!(blocked.needs_key && !blocked.ready);

        let phone = keyboard_status(&db, &reach(false, true)).await;
        assert_eq!(phone.line, "Apple Speech · on this phone");
        assert!(phone.ready && !phone.needs_key);
        assert_eq!(
            phone.live_model.as_deref(),
            Some(sv_domain::models::APPLE_SPEECH)
        );

        save_key(&db).await;
        let online = keyboard_status(&db, &reach(true, true)).await;
        assert_eq!(online.line, "Groq Whisper · online");
        assert!(online.ready);
        assert_eq!(online.max_seconds, 300);

        let offline = keyboard_status(&db, &reach(false, false)).await;
        assert!(!offline.ready && !offline.needs_key);
    }

    #[tokio::test]
    async fn the_keyboards_read_their_settings_from_the_status() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        let compact = keyboard_status(&db, &reach(true, false)).await;
        assert_eq!(compact.keyboard_style, KeyboardStyle::Compact);
        assert!(compact.full_keyboard);
        assert!(compact.keyboard_haptics);

        let patch = sv_domain::SettingsPatch {
            keyboard_style: Some(KeyboardStyle::Full),
            full_keyboard: Some(false),
            keyboard_haptics: Some(false),
            live_transcript: Some(false),
            ..Default::default()
        };
        db.update_settings(patch).await.unwrap();
        let full = keyboard_status(&db, &reach(true, false)).await;
        assert_eq!(full.keyboard_style, KeyboardStyle::Full);
        assert_eq!(full.live_model, None);
        let json = serde_json::to_value(&full).unwrap();
        assert_eq!(json["keyboardStyle"], "full");
        assert_eq!(json["fullKeyboard"], false);
        assert_eq!(json["keyboardHaptics"], false);
    }

    struct Phone(Reach);

    impl PhoneSpeech for Phone {
        async fn reach(&self, _: &Settings) -> Reach {
            self.0.clone()
        }

        async fn transcribe(&self, request: PhoneRequest<'_>) -> AppResult<PhoneTranscript> {
            Err(AppError::other(request.model))
        }
    }

    fn reach(online: bool, apple_speech: bool) -> Phone {
        Phone(Reach {
            online,
            offers_models: true,
            ready_models: apple_speech
                .then(|| sv_domain::models::APPLE_SPEECH.to_owned())
                .into_iter()
                .collect(),
        })
    }

    async fn save_key(db: &Db) {
        db.secret(sv_storage::secrets::GROQ_API_KEY)
            .await
            .write("test-key")
            .unwrap();
    }
}
