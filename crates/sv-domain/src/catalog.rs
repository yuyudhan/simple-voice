// FilePath: crates/sv-domain/src/catalog.rs
//! The fixed list of on-device models: voice models (Settings → Transcription), language models
//! (Settings → Formatting; also meetings), the meeting speaker diarization model and Parakeet's
//! dictionary booster (Settings → Transcription). Live status, download size, license and
//! provenance come from the engine helper; display names come from
//! `models::model_name`, which history shares.

use crate::languages::{model_language, Language};
use crate::models::{
    APPLE_INTELLIGENCE, APPLE_SPEECH, DIARIZER, FLUID_SPEECH_PICO, INDIC_HINGLISH, LOCAL_LLM,
    PARAKEET_FLASH, PARAKEET_TDT_V2, PARAKEET_TDT_V3, PARAKEET_VOCABULARY, TINY_ASR, TRANSLATOR,
    WHISPER_HINGLISH, WHISPER_TURBO,
};
use crate::{ModelKind, ModelProvider, Settings};

/// The dictation languages a local model writes the way the user chose them (language and
/// script); what Smart Select routes by.
#[derive(Debug, Clone, Copy)]
pub enum Coverage {
    /// Exactly these registry tags.
    Tags(&'static [&'static str]),
    /// Every language in its own script, none of the romanised variants.
    NativeScripts,
}

impl Coverage {
    pub fn covers(self, language: &Language) -> bool {
        match self {
            Self::Tags(tags) => tags.contains(&language.tag),
            Self::NativeScripts => !language.is_variant(),
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct CatalogEntry {
    pub id: &'static str,
    pub kind: ModelKind,
    pub provider: ModelProvider,
    pub subtitle: &'static str,
    pub speed: u8,
    pub accuracy: u8,
    pub languages: &'static str,
    /// Download size shown until the helper reports the real one; `None` for models built
    /// into macOS.
    pub size_mb: Option<u32>,
    /// `None`: never a Smart Select candidate (streaming-only, locale-bound, LLM and
    /// diarization models).
    pub covers: Option<Coverage>,
}

/// Languages Parakeet TDT v3 transcribes; also the hints `parakeet_hint` may give it.
pub const PARAKEET_V3_LANGUAGES: &[&str] = &[
    "bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it", "lv", "lt", "mt",
    "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk",
];

pub const CATALOG: &[CatalogEntry] = &[
    CatalogEntry {
        id: PARAKEET_TDT_V3,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Parakeet,
        subtitle: "Blazing Fast — Multilingual",
        speed: 100,
        accuracy: 92,
        languages: "25 European languages",
        size_mb: Some(480),
        covers: Some(Coverage::Tags(PARAKEET_V3_LANGUAGES)),
    },
    CatalogEntry {
        id: PARAKEET_TDT_V2,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Parakeet,
        subtitle: "Blazing Fast — English",
        speed: 100,
        accuracy: 96,
        languages: "English",
        size_mb: Some(480),
        covers: Some(Coverage::Tags(&["en"])),
    },
    CatalogEntry {
        id: PARAKEET_FLASH,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Parakeet,
        subtitle: "Streaming Parakeet for the lowest latency",
        speed: 100,
        accuracy: 75,
        languages: "English",
        size_mb: Some(250),
        covers: None,
    },
    // Not a Smart Select candidate: its 25-language accuracy is unpublished (FluidVoice reports
    // English only), so it runs only when chosen.
    CatalogEntry {
        id: FLUID_SPEECH_PICO,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Parakeet,
        subtitle: "FluidVoice's compressed Parakeet — a third of the size, as fast",
        speed: 100,
        accuracy: 91,
        languages: "25 European languages",
        size_mb: Some(161),
        covers: None,
    },
    CatalogEntry {
        id: WHISPER_TURBO,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Whisper,
        subtitle: "Whisper Large v3 Turbo on this Mac — Multilingual",
        speed: 70,
        accuracy: 90,
        languages: "99 languages incl. Hindi",
        size_mb: Some(1640),
        covers: Some(Coverage::NativeScripts),
    },
    CatalogEntry {
        id: WHISPER_HINGLISH,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Whisper,
        subtitle: "Whisper tuned for Hinglish — writes Hindi in Latin script",
        speed: 55,
        accuracy: 92,
        languages: "Hindi, Hinglish (romanised) and English",
        size_mb: Some(3100),
        covers: Some(Coverage::Tags(&["en", "hi-Latn"])),
    },
    // Indic-Transcribe-Flex decoded with its <|romanized|> prompt: Roman Hinglish from the model
    // itself. The licence (Indic Open Model License v1.0) asks for this credit wherever it runs.
    CatalogEntry {
        id: INDIC_HINGLISH,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Canary,
        subtitle: "Built with Indic-Transcribe-Flex from Bodhan AI / AI4Bharat",
        speed: 85,
        accuracy: 92,
        languages: "Hindi, Hinglish (romanised) and English",
        size_mb: Some(698),
        covers: Some(Coverage::Tags(&["en", "hi-Latn"])),
    },
    // Not a Smart Select candidate: it runs only when chosen (docs/internal/development.md has the
    // measurements the speed and accuracy bars come from).
    CatalogEntry {
        id: TINY_ASR,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Telegram,
        subtitle: "Smallest download, runs on the CPU. Hears one language per recording",
        speed: 95,
        accuracy: 78,
        languages: "English, Hindi and Marathi (Devanagari), Urdu, Spanish, Italian, Portuguese",
        size_mb: Some(70),
        covers: None,
    },
    CatalogEntry {
        id: APPLE_SPEECH,
        kind: ModelKind::Transcription,
        provider: ModelProvider::Apple,
        subtitle: "On-device, built into macOS 26+",
        speed: 85,
        accuracy: 80,
        languages: "On-device locales",
        size_mb: None,
        covers: None,
    },
    CatalogEntry {
        id: APPLE_INTELLIGENCE,
        kind: ModelKind::PostProcessing,
        provider: ModelProvider::Apple,
        subtitle: "On-device formatting, macOS 26+",
        speed: 80,
        accuracy: 80,
        languages: "Apple Intelligence languages",
        size_mb: None,
        covers: None,
    },
    CatalogEntry {
        id: LOCAL_LLM,
        kind: ModelKind::PostProcessing,
        provider: ModelProvider::Llm,
        subtitle: "Runs on this Mac with llama.cpp — formatting, edits and meetings, offline",
        speed: 60,
        accuracy: 85,
        languages: "Multilingual",
        size_mb: Some(2_497),
        covers: None,
    },
    CatalogEntry {
        id: DIARIZER,
        kind: ModelKind::Diarization,
        provider: ModelProvider::Diarizer,
        subtitle: "Tells meeting speakers apart on this Mac",
        speed: 90,
        accuracy: 80,
        languages: "Any language",
        size_mb: Some(22),
        covers: None,
    },
    CatalogEntry {
        id: TRANSLATOR,
        kind: ModelKind::Translation,
        provider: ModelProvider::Translator,
        subtitle: "Dedicated translation model for meetings, on this Mac",
        speed: 60,
        accuracy: 85,
        languages: "400+ languages",
        size_mb: Some(1_859),
        covers: None,
    },
    CatalogEntry {
        id: PARAKEET_VOCABULARY,
        kind: ModelKind::Vocabulary,
        provider: ModelProvider::Parakeet,
        subtitle: "Spells your Dictionary's names in Parakeet dictations from the audio",
        speed: 90,
        accuracy: 85,
        languages: "English names",
        size_mb: Some(103),
        covers: None,
    },
];

/// The one language the engine is told. Apple Speech needs its locale. Parakeet TDT v3 without a
/// hint guesses among its European languages and writes English heard with an accent, or a
/// language it does not know, in French or another of them (T6382); Fluid Speech Pico is the same
/// model compressed (its joint has no top-K outputs, so the engine drops the hint for it). Every
/// other model gets none.
pub fn engine_language<'a>(settings: &'a Settings, model: &str) -> Option<&'a str> {
    match model {
        // Apple locales exist per spoken language; a script variant is heard as its base.
        APPLE_SPEECH => settings.languages.first().map(|code| model_language(code)),
        PARAKEET_TDT_V3 | FLUID_SPEECH_PICO => parakeet_hint(&settings.languages),
        _ => None,
    }
}

/// English when it is selected, else the first selected language Parakeet TDT v3 knows; none
/// when it knows none of them. The engine's hint keeps v3 to that language's script.
fn parakeet_hint(languages: &[String]) -> Option<&'static str> {
    let spoken = || languages.iter().map(|tag| model_language(tag));
    if spoken().any(|code| code == "en") {
        return Some("en");
    }
    spoken().find_map(|code| {
        PARAKEET_V3_LANGUAGES
            .iter()
            .copied()
            .find(|known| *known == code)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings(model: &str, languages: &[&str]) -> Settings {
        Settings {
            transcription_model: model.to_owned(),
            languages: languages.iter().map(|tag| (*tag).to_owned()).collect(),
            ..Settings::default()
        }
    }

    #[test]
    fn apple_speech_hears_a_script_variant_as_its_base() {
        let variant_first = settings(APPLE_SPEECH, &["hi-Latn", "en"]);
        assert_eq!(engine_language(&variant_first, APPLE_SPEECH), Some("hi"));
        let english_first = settings(APPLE_SPEECH, &["en", "hi-Latn"]);
        assert_eq!(engine_language(&english_first, APPLE_SPEECH), Some("en"));
    }

    /// T6382: Dinesh dictates with Parakeet TDT v3 and English, Hindi, Hinglish and Telugu
    /// selected; without a hint v3 guessed among its European languages (an English word came out
    /// in its French spelling). It is told only a language it knows, English whenever selected.
    #[test]
    fn parakeet_v3_is_told_english_when_english_is_among_the_languages() {
        let dinesh = ["en", "hi", "hi-Latn", "te"];
        for model in [PARAKEET_TDT_V3, FLUID_SPEECH_PICO] {
            assert_eq!(
                engine_language(&settings(model, &dinesh), model),
                Some("en"),
                "{model}"
            );
            let english_last = settings(model, &["hi-Latn", "te", "en"]);
            assert_eq!(engine_language(&english_last, model), Some("en"), "{model}");
            let german = settings(model, &["hi", "de", "fr"]);
            assert_eq!(engine_language(&german, model), Some("de"), "{model}");
            let unknown = settings(model, &["hi", "hi-Latn", "te"]);
            assert_eq!(engine_language(&unknown, model), None, "{model}");
        }
        // Whisper gets the selected languages in its own field, never a single hint.
        assert_eq!(
            engine_language(&settings(WHISPER_TURBO, &dinesh), WHISPER_TURBO),
            None
        );
    }
}
