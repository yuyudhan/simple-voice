// FilePath: src/features/settings/groq/GroqModelCard.tsx
// Groq Whisper as one card in the voice model list. Picking the card opens its setup right
// there: what leaves the Mac, the API key and, once a key is saved, the button that makes Groq
// transcribe. While Groq transcribes, the on-device model chosen before stays the fallback and
// still transcribes meetings; picking any on-device card switches Groq off. The saved key is
// looked up only in the opened setup, never just because the list was shown (T934).
import { useState } from "react";
import { Cloud } from "lucide-react";
import { useSettings } from "../../../app/SettingsContext";
import { Badge, Button, Select, type SelectOption } from "../../../ui";
import { CloudNotice, GroqKeyField } from "./GroqKeyField";
import { useGroqKey } from "./useGroqKey";
import "../models/models.css";
import "./groq.css";

const WHISPER_MODELS: SelectOption<string>[] = [
    { value: "whisper-large-v3-turbo", label: "Whisper Large v3 Turbo (faster)" },
    { value: "whisper-large-v3", label: "Whisper Large v3 (most accurate)" },
];

export function GroqModelCard() {
    const { settings } = useSettings();
    const [opened, setOpened] = useState(false);
    const on = settings.transcriptionProvider === "groq";

    return (
        <div className={on ? "sv-model sv-model--groq is-active" : "sv-model sv-model--groq"}>
            <button
                type="button"
                role="radio"
                aria-checked={on}
                aria-expanded={on || opened}
                className="sv-model__pick"
                onClick={() => {
                    setOpened(true);
                }}
            >
                <span className="sv-model__radio" aria-hidden="true" />
                <span className="sv-provider sv-provider--groq" aria-label="Groq">
                    <Cloud size={15} strokeWidth={1.8} />
                </span>
                <span className="sv-model__text">
                    <span className="sv-model__name">
                        Groq Whisper
                        <Badge tone="accent" title="Runs on Groq's servers, not on this Mac">
                            Cloud
                        </Badge>
                    </span>
                    <span className="sv-model__subtitle">
                        Fast and accurate in 99 languages, on Groq's servers with your own free API
                        key.
                    </span>
                    <span className="sv-model__meta">
                        <span>Needs internet · nothing to download</span>
                    </span>
                </span>
            </button>
            {(on || opened) && <GroqSetup />}
        </div>
    );
}

function GroqSetup() {
    const { settings, update } = useSettings();
    const groq = useGroqKey();
    const on = settings.transcriptionProvider === "groq";

    return (
        <div className="sv-model__setup sv-groq-panel">
            <CloudNotice>
                Audio leaves this Mac. Each dictation's recording, with your dictionary words as
                spelling hints, is uploaded to Groq (api.groq.com) under your account. While Groq
                transcribes, text around the cursor is never read for context. Your on-device model
                takes over when Groq fails or is slow, and always transcribes meetings.
            </CloudNotice>
            <GroqKeyField groq={groq} />
            {on ? (
                <div className="sv-groq-setup__row">
                    <Select
                        label="Groq model"
                        value={settings.groqWhisperModel}
                        options={WHISPER_MODELS}
                        onChange={(groqWhisperModel) => {
                            void update({ groqWhisperModel });
                        }}
                    />
                </div>
            ) : (
                groq.saved === true && (
                    <div className="sv-groq-setup__row">
                        <Button
                            size="sm"
                            onClick={() => {
                                void update({ transcriptionProvider: "groq" });
                            }}
                        >
                            Use Groq for dictation
                        </Button>
                    </div>
                )
            )}
        </div>
    );
}
