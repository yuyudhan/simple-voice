// FilePath: apps/mobile/src/features/settings/pages/LanguagePage.tsx
import { useState } from "react";
import { Check } from "lucide-react";
import {
    FALLBACK_HINT,
    matchesLanguage,
    useLanguageChoice,
} from "../../../../../../src/features/settings/transcription/useLanguageChoice";
import type { LanguageInfo } from "../../../../../../src/lib/api";
import { languageOf, useLanguages } from "../../../../../../src/lib/useLanguages";
import { Select, SettingRow, SettingsGroup, Spinner, TextField } from "../../../../../../src/ui";
import { LinkRow } from "../LinkRow";
import { TOPIC_TITLE } from "../topics";

type Choice = ReturnType<typeof useLanguageChoice>;

function LanguageRow({ language, choice }: { language: LanguageInfo; choice: Choice }) {
    const on = choice.selected.includes(language.tag);
    return (
        <button
            type="button"
            role="checkbox"
            aria-checked={on}
            className="svm-row"
            // One language always stays.
            disabled={on && choice.selected.length === 1}
            onClick={() => {
                choice.toggle(language.tag);
            }}
        >
            <span className="svm-row__text">
                <span className="svm-row__title">{language.name}</span>
                {language.script !== null && (
                    <span className="svm-row__value">{language.script}</span>
                )}
            </span>
            <Check className="svm-row__check" aria-hidden="true" />
        </button>
    );
}

function Loading({ error }: { error: string | null }) {
    if (error === null) return <Spinner />;
    return (
        <p className="sv-inline-error" role="alert">
            {error}
        </p>
    );
}

/** The languages in use and the common ones; the long list is a page of its own. */
export function LanguagePage({ onMore }: { onMore: () => void }) {
    const { languages, loadError } = useLanguages();
    if (languages === null) return <Loading error={loadError} />;
    return <Chosen registry={languages} onMore={onMore} />;
}

function Chosen({ registry, onMore }: { registry: LanguageInfo[]; onMore: () => void }) {
    const choice = useLanguageChoice(registry);
    const shown = registry.filter(
        (language) => language.primary || choice.selected.includes(language.tag),
    );
    return (
        <>
            <SettingsGroup title="You speak">
                {shown.map((language) => (
                    <LanguageRow key={language.tag} language={language} choice={choice} />
                ))}
                <LinkRow title={TOPIC_TITLE.moreLanguages} topic="moreLanguages" onClick={onMore} />
            </SettingsGroup>
            <SettingsGroup title="Advanced">
                <SettingRow title="Fallback language" description={FALLBACK_HINT}>
                    <Select
                        ariaLabel="Fallback language"
                        value={choice.fallback}
                        options={choice.fallbackChoices.map((tag) => ({
                            value: tag,
                            label: languageOf(registry, tag).name,
                        }))}
                        onChange={choice.setFallback}
                    />
                </SettingRow>
            </SettingsGroup>
        </>
    );
}

export function MoreLanguagesPage() {
    const { languages, loadError } = useLanguages();
    if (languages === null) return <Loading error={loadError} />;
    return <EveryLanguage registry={languages} />;
}

function EveryLanguage({ registry }: { registry: LanguageInfo[] }) {
    const choice = useLanguageChoice(registry);
    const [query, setQuery] = useState("");
    const matches = registry.filter((language) => matchesLanguage(language, query));
    return (
        <>
            <TextField
                type="search"
                aria-label="Search languages"
                placeholder="Search"
                autoComplete="off"
                value={query}
                onChange={(event) => {
                    setQuery(event.target.value);
                }}
            />
            {matches.length > 0 ? (
                <SettingsGroup>
                    {matches.map((language) => (
                        <LanguageRow key={language.tag} language={language} choice={choice} />
                    ))}
                </SettingsGroup>
            ) : (
                <p className="sv-inline-note" role="status">
                    No language matches “{query.trim()}”.
                </p>
            )}
        </>
    );
}
