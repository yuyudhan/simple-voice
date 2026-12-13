// FilePath: src/features/settings/groq/GroqTranscriptionGroup.tsx
// Settings → Transcription: where dictation runs, on this Mac or on Groq Whisper, and, only once
// Groq is chosen, its model, what leaves the Mac and the key. On this Mac is the default; with
// Groq the on-device model stays chosen as the backup and still transcribes meetings. The saved
// key is only looked up while Groq is on or after the user picks it, never just because the page
// was shown.
import { useEffect, useRef, useState } from "react";
import { Cloud, Laptop } from "lucide-react";
import { useSettings } from "../../../app/SettingsContext";
import { isLinux } from "../../../lib/platform";
import {
    Segmented,
    Select,
    SettingRow,
    SettingsGroup,
    type SegmentedOption,
    type SelectOption,
} from "../../../ui";
import { CloudNotice, GroqKeyField } from "./GroqKeyField";
import { useGroqKey } from "./useGroqKey";
import "../common.css";
import "./groq.css";

type Where = "local" | "cloud";

const QUESTION = "Where should dictation run?";

const WHERE_OPTIONS: SegmentedOption<Where>[] = [
    { value: "local", label: isLinux ? "On this computer" : "On this Mac", icon: <Laptop /> },
    { value: "cloud", label: "Cloud (Groq)", icon: <Cloud /> },
];

const WHISPER_MODELS: SelectOption<string>[] = [
    { value: "whisper-large-v3-turbo", label: "Whisper Large v3 Turbo (faster)" },
    { value: "whisper-large-v3", label: "Whisper Large v3 (most accurate)" },
];

const LOCAL_DESCRIPTION = `The on-device model below transcribes every dictation. Audio never leaves this ${isLinux ? "computer" : "Mac"}.`;

const CLOUD_DESCRIPTION =
    "Sends each dictation's recording to Groq Whisper with your own API key. The on-device model below takes over when Groq fails or is slow, and always transcribes meetings.";

export function GroqTranscriptionGroup() {
    const { settings, update } = useSettings();
    const [picked, setPicked] = useState(false);
    const on = settings.transcriptionProvider === "groq";
    const where: Where = on || picked ? "cloud" : "local";

    const choose = (next: Where) => {
        setPicked(next === "cloud");
        if (next === "local" && on) void update({ transcriptionProvider: "local" });
    };

    return (
        <SettingsGroup title="Where dictation runs">
            <SettingRow
                title={QUESTION}
                description={where === "cloud" ? CLOUD_DESCRIPTION : LOCAL_DESCRIPTION}
            >
                <Segmented
                    label={QUESTION}
                    value={where}
                    options={WHERE_OPTIONS}
                    onChange={choose}
                />
            </SettingRow>
            {where === "cloud" && <GroqTranscriptionSetup />}
        </SettingsGroup>
    );
}

/** Mounted only once Groq is chosen: picking it switches dictation over as soon as a key is saved. */
function GroqTranscriptionSetup() {
    const { settings, update } = useSettings();
    const groq = useGroqKey();
    const on = settings.transcriptionProvider === "groq";
    // Mounted while Groq is off means the user just picked it; switch over once, so a later
    // change elsewhere is never undone from here.
    const switchPending = useRef(!on);

    useEffect(() => {
        if (!switchPending.current || on || groq.saved !== true) return;
        switchPending.current = false;
        void update({ transcriptionProvider: "groq" });
    }, [on, groq.saved, update]);

    return (
        <>
            <SettingRow title="Groq model" description="Both understand the same languages.">
                <Select
                    ariaLabel="Groq Whisper model"
                    value={settings.groqWhisperModel}
                    options={WHISPER_MODELS}
                    onChange={(groqWhisperModel) => {
                        void update({ groqWhisperModel });
                    }}
                />
            </SettingRow>
            <div className="sv-groq-panel">
                {!on && groq.saved === false && (
                    <p className="sv-inline-note" role="status">
                        Save a Groq API key below to move dictation to Groq.
                    </p>
                )}
                <CloudNotice>
                    Audio leaves this Mac. Each dictation's recording, with your dictionary words as
                    spelling hints, is uploaded to Groq (api.groq.com) under your account. While
                    Groq is on, text around the cursor is never read for context. Turn this off to
                    keep everything on this Mac.
                </CloudNotice>
                <GroqKeyField groq={groq} />
            </div>
        </>
    );
}
