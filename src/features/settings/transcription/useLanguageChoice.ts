// FilePath: src/features/settings/transcription/useLanguageChoice.ts
// The rules every language picker follows: at least one language always stays selected, and the
// fallback is always one of the selected languages that may be a fallback (a romanised variant
// never is).
import { useSettings } from "../../../app/SettingsContext";
import type { LanguageInfo } from "../../../lib/api";
import { languageOf } from "../../../lib/useLanguages";

// Users read "fallback" as the engine Groq falls back to, so the hint says it is a language.
export const FALLBACK_HINT =
    "Speech in any other language is transcribed as the fallback language. This picks a " +
    "language, not which engine transcribes.";

export function matchesLanguage(language: LanguageInfo, query: string): boolean {
    const needle = query.trim().toLowerCase();
    return (
        language.name.toLowerCase().includes(needle) ||
        language.tag.toLowerCase() === needle ||
        (language.script?.toLowerCase().includes(needle) ?? false)
    );
}

export function useLanguageChoice(registry: LanguageInfo[]) {
    const { settings, update } = useSettings();
    const selected = settings.languages;
    const canFallBack = (tag: string) => languageOf(registry, tag).fallback;
    const choices = selected.filter(canFallBack);

    const setLanguages = (languages: string[]) => {
        const next = languages.filter(canFallBack);
        // With no selected language able to be the fallback, the stored one stays as it is.
        const fallbackLanguage = next.includes(settings.fallbackLanguage)
            ? settings.fallbackLanguage
            : (next[0] ?? settings.fallbackLanguage);
        void update({ languages, fallbackLanguage });
    };

    return {
        selected,
        fallback: settings.fallbackLanguage,
        fallbackChoices: choices.length > 0 ? choices : [settings.fallbackLanguage],
        toggle: (tag: string) => {
            if (!selected.includes(tag)) setLanguages([...selected, tag]);
            else if (selected.length > 1) setLanguages(selected.filter((t) => t !== tag));
        },
        setFallback: (fallbackLanguage: string) => {
            void update({ fallbackLanguage });
        },
    };
}
