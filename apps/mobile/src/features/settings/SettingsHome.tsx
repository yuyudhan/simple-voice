// FilePath: apps/mobile/src/features/settings/SettingsHome.tsx
import type { ReactNode } from "react";
import {
    AudioLines,
    Info,
    Keyboard,
    Languages,
    Mic,
    ShieldCheck,
    SunMoon,
    Type,
    type LucideIcon,
} from "lucide-react";
import { useSettings } from "../../../../../src/app/SettingsContext";
import { languageOf, useLanguages } from "../../../../../src/lib/useLanguages";
import type { ModelInfo, Settings } from "../../../../../src/lib/api";
import { PageHeader, SettingsGroup } from "../../../../../src/ui";
import { IS_IPHONE } from "../../app/device";
import type { Topic } from "../../app/useNavigation";
import { LinkRow } from "./LinkRow";
import { count, TOPIC_TITLE } from "./topics";
import { readyLabel } from "./pages/RecordingPage";

const STYLE = { formal: "Formal", casual: "Casual" } as const;
const THEME = { system: "System", light: "Light", dark: "Dark" } as const;
const KEYBOARD = { compact: "Compact", full: "Full" } as const;

const ICON = {
    language: Languages,
    voice: AudioLines,
    recording: Mic,
    text: Type,
    keyboard: Keyboard,
    appearance: SunMoon,
    privacy: ShieldCheck,
    about: Info,
} satisfies Partial<Record<Topic, LucideIcon>>;

type HomeTopic = keyof typeof ICON;

// Android has one voice (Groq, whose key is under Privacy and keys) and records in its keyboard.
const GROUPS: HomeTopic[][] = [
    IS_IPHONE ? ["language", "voice", "recording", "text"] : ["language", "text"],
    ["keyboard", "appearance"],
    ["privacy", "about"],
];

function keyboardValue(settings: Settings): string {
    if (!IS_IPHONE) return KEYBOARD[settings.keyboardStyle];
    return settings.fullKeyboard ? "Full" : "Voice bar only";
}

function useLanguageValue(tags: string[]): string | undefined {
    const { languages } = useLanguages();
    if (languages === null) return undefined;
    if (tags.length > 2) return count(tags.length, "language", "languages");
    return tags.map((tag) => languageOf(languages, tag).name).join(", ");
}

interface SettingsHomeProps {
    /** What still blocks dictation, above the topics. */
    notice: ReactNode;
    models: ModelInfo[] | null;
    /** Id of the voice model a dictation uses. */
    voice: string;
    keySaved: boolean | null;
    onOpen: (topic: Topic) => void;
}

/** The first Settings page: every topic with what is set now, and nothing to change by mistake. */
export function SettingsHome({ notice, models, voice, keySaved, onOpen }: SettingsHomeProps) {
    const { settings } = useSettings();
    const value: Record<HomeTopic, string | undefined> = {
        language: useLanguageValue(settings.languages),
        voice: models?.find((model) => model.id === voice)?.name,
        recording: readyLabel(settings.sessionMinutes),
        text: STYLE[settings.style],
        keyboard: keyboardValue(settings),
        appearance: THEME[settings.theme],
        privacy: keySaved === null ? undefined : keySaved ? "Key saved" : "No key",
        about: undefined,
    };
    return (
        <>
            <PageHeader title="Settings" />
            {notice}
            <div className="svm-groups">
                {GROUPS.map((group) => (
                    <SettingsGroup key={group.join()}>
                        {group.map((topic) => (
                            <LinkRow
                                key={topic}
                                title={TOPIC_TITLE[topic]}
                                value={value[topic]}
                                icon={ICON[topic]}
                                topic={topic}
                                onClick={() => {
                                    onOpen(topic);
                                }}
                            />
                        ))}
                    </SettingsGroup>
                ))}
            </div>
        </>
    );
}
