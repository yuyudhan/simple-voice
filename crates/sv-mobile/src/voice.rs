// FilePath: crates/sv-mobile/src/voice.rs
//! What transcribes a dictation on a phone: Groq, or a model that runs on the phone itself
//! (MB-4). A phone model keeps the dictation on the phone from start to end, so its text gets
//! the deterministic rules only and never reaches Groq.

use std::future::Future;
use std::path::Path;

use sv_domain::models::{model_name, APPLE_SPEECH, GROQ_WHISPER};
use sv_domain::{AppResult, Settings};

pub(crate) const NO_GROQ_KEY: &str = "Add your Groq key in the Simple Voice app";
const NO_VOICE_MODEL: &str = "Choose a voice model in the Simple Voice app";
const OFFLINE: &str = "No internet · can't dictate";

/// Where a dictation can be transcribed right now.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Reach {
    pub online: bool,
    /// This phone offers its own voice models (iPhone).
    pub offers_models: bool,
    /// The ones that can transcribe now: downloaded, or built into the phone.
    pub ready_models: Vec<String>,
}

impl Reach {
    fn is_ready(&self, model: &str) -> bool {
        self.ready_models.iter().any(|ready| ready == model)
    }
}

/// One recording for a model on the phone.
#[derive(Debug, Clone, Copy)]
pub struct PhoneRequest<'a> {
    pub model: &'a str,
    pub wav_path: &'a Path,
    /// The one language the model is told, when it takes one.
    pub language: Option<&'a str>,
    /// The dictation languages, for models that detect one of them.
    pub languages: &'a [String],
    /// The Dictionary's names, for models that lean towards them.
    pub vocabulary: &'a [String],
}

#[derive(Debug, Clone)]
pub struct PhoneTranscript {
    pub text: String,
    pub language: Option<String>,
}

/// The phone's own speech models. The iPhone app answers through its Swift engine.
pub trait PhoneSpeech: Sync {
    fn reach(&self, settings: &Settings) -> impl Future<Output = Reach> + Send;
    fn transcribe(
        &self,
        request: PhoneRequest<'_>,
    ) -> impl Future<Output = AppResult<PhoneTranscript>> + Send;
}

/// What a dictation would use now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum Voice {
    Groq,
    Phone(String),
}

impl Voice {
    /// The model id history records.
    pub(crate) fn model(&self) -> &str {
        match self {
            Self::Groq => GROQ_WHISPER,
            Self::Phone(model) => model,
        }
    }
}

/// Why nothing can transcribe right now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Blocked {
    pub(crate) line: String,
    /// Only a step in the app fixes it (a key, a choice, a download), not waiting.
    pub(crate) needs_app: bool,
}

/// The voice the user chose, if it can run. Another one never steps in for a chosen phone model:
/// that could send speech meant to stay on the phone to Groq. Before any choice, a saved Groq
/// key means Groq (every phone set up before phone models existed), else Apple Speech runs.
pub(crate) fn choose(settings: &Settings, has_key: bool, reach: &Reach) -> Result<Voice, Blocked> {
    match settings.phone_model.as_str() {
        GROQ_WHISPER => groq(settings, has_key, reach),
        "" if has_key || !reach.offers_models => groq(settings, has_key, reach),
        "" if reach.is_ready(APPLE_SPEECH) => Ok(Voice::Phone(APPLE_SPEECH.to_owned())),
        "" => Err(in_app(NO_VOICE_MODEL.to_owned())),
        model if reach.is_ready(model) => Ok(Voice::Phone(model.to_owned())),
        model => {
            let name = model_name(model).unwrap_or(model);
            Err(in_app(format!("{name} is not ready · open Simple Voice")))
        }
    }
}

/// A missing key outranks a missing connection: it does not fix itself.
fn groq(settings: &Settings, has_key: bool, reach: &Reach) -> Result<Voice, Blocked> {
    if !has_key {
        return Err(in_app(NO_GROQ_KEY.to_owned()));
    }
    if reach.online {
        return Ok(Voice::Groq);
    }
    if settings.apple_speech_offline && reach.is_ready(APPLE_SPEECH) {
        return Ok(Voice::Phone(APPLE_SPEECH.to_owned()));
    }
    Err(Blocked {
        line: OFFLINE.to_owned(),
        needs_app: false,
    })
}

fn in_app(line: String) -> Blocked {
    Blocked {
        line,
        needs_app: true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reach(online: bool, ready: &[&str]) -> Reach {
        Reach {
            online,
            offers_models: true,
            ready_models: ready.iter().map(|id| (*id).to_owned()).collect(),
        }
    }

    fn chosen(model: &str) -> Settings {
        Settings {
            phone_model: model.to_owned(),
            ..Settings::default()
        }
    }

    fn apple() -> Voice {
        Voice::Phone(APPLE_SPEECH.to_owned())
    }

    fn line(result: Result<Voice, Blocked>) -> String {
        result.unwrap_err().line
    }

    #[test]
    fn a_chosen_phone_model_needs_no_key_and_no_internet() {
        for online in [true, false] {
            for has_key in [true, false] {
                let voice = choose(
                    &chosen(APPLE_SPEECH),
                    has_key,
                    &reach(online, &[APPLE_SPEECH]),
                );
                assert_eq!(voice, Ok(apple()));
            }
        }
    }

    #[test]
    fn groq_never_steps_in_for_a_phone_model_that_is_not_ready() {
        let blocked = choose(&chosen(APPLE_SPEECH), true, &reach(true, &[])).unwrap_err();
        assert_eq!(
            blocked.line,
            "Apple Speech is not ready · open Simple Voice"
        );
        assert!(blocked.needs_app);
    }

    #[test]
    fn before_any_choice_a_key_means_groq_and_none_means_apple_speech() {
        let none = Settings::default();
        let ready = reach(true, &[APPLE_SPEECH]);
        assert_eq!(choose(&none, true, &ready), Ok(Voice::Groq));
        assert_eq!(choose(&none, false, &ready), Ok(apple()));
        assert_eq!(
            line(choose(&none, false, &reach(true, &[]))),
            NO_VOICE_MODEL
        );
        // Android has no models of its own to choose from.
        let android = Reach {
            online: true,
            ..Reach::default()
        };
        assert_eq!(line(choose(&none, false, &android)), NO_GROQ_KEY);
    }

    #[test]
    fn groq_offline_falls_back_to_apple_speech_only_when_allowed() {
        let offline = reach(false, &[APPLE_SPEECH]);
        let groq = chosen(GROQ_WHISPER);
        assert_eq!(line(choose(&groq, false, &offline)), NO_GROQ_KEY);
        assert_eq!(choose(&groq, true, &offline), Ok(apple()));
        assert_eq!(line(choose(&groq, true, &reach(false, &[]))), OFFLINE);
        let off = Settings {
            apple_speech_offline: false,
            ..groq
        };
        assert_eq!(line(choose(&off, true, &offline)), OFFLINE);
    }
}
