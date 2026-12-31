// FilePath: apps/mobile/src/features/settings/MobileSettings.tsx
// Settings in steps: a short first page, and one page per topic opened on top of it. What several
// pages show (setup, the key, the models and a download under way) lives here, so it goes on
// while pages open and close.
import { useCallback, useEffect, useRef, type CSSProperties, type ReactNode } from "react";
import type { Page } from "../../../../../src/app/ShellContext";
import { useGroqKey } from "../../../../../src/features/settings/groq/useGroqKey";
import "../../../../../src/features/settings/models/models.css";
import { IS_IPHONE } from "../../app/device";
import type { Topic } from "../../app/useNavigation";
import { useTextScale } from "../../app/useTextScale";
import { KeyboardChecklist } from "../setup/KeyboardChecklist";
import type { KeyboardRequest, KeyboardStep } from "../setup/setupApi";
import { SetupNotice } from "../setup/SetupNotice";
import { setupSteps } from "../setup/setupSteps";
import { useKeyboardSetup } from "../setup/useKeyboardSetup";
import { useVoiceReady } from "../voice/useVoiceReady";
import { GROQ, useActiveVoice, usePhoneModels } from "../voice/VoicePicker";
import { AboutPage } from "./pages/AboutPage";
import { AppearancePage } from "./pages/AppearancePage";
import { KeyboardPage } from "./pages/KeyboardPage";
import { LanguagePage, MoreLanguagesPage } from "./pages/LanguagePage";
import { PrivacyPage } from "./pages/PrivacyPage";
import { RecordingPage } from "./pages/RecordingPage";
import { AppStylesPage, TextPage } from "./pages/TextPage";
import { VoicePage } from "./pages/VoicePage";
import { SettingsHome } from "./SettingsHome";
import { SettingsPage } from "./SettingsPage";
import { TOPIC_TITLE } from "./topics";
import "./settings.css";

/** The iPhone's accessibility text sizes start at 28 points of body text, 1.65 times the default. */
const LARGE_TEXT = 1.6;

const DESCRIPTION: Partial<Record<Topic, string>> = {
    voice: "Models on this iPhone work without internet or a key, and nothing you say leaves it. Groq also formats the text with AI.",
};

interface MobileSettingsProps {
    /** The pages open on top of the first one, the shown one last. */
    topics: Topic[];
    onOpen: (topic: Topic) => void;
    onBack: () => void;
    onNavigate: (page: Page) => void;
    request: KeyboardRequest | null;
    onRequest: (next: KeyboardRequest | null) => void;
    onOpenGuide: () => void;
}

/** Moves the reading position to the page that opened, or back to the row that had opened one. */
function usePageFocus(topics: Topic[]) {
    const root = useRef<HTMLDivElement>(null);
    const before = useRef(topics);
    useEffect(() => {
        const closed = before.current.length > topics.length ? before.current[topics.length] : null;
        const opened = before.current.length < topics.length;
        before.current = topics;
        if (closed) {
            root.current
                ?.querySelector<HTMLElement>(`[data-topic="${closed}"]`)
                ?.focus({ preventScroll: true });
        } else if (opened) {
            root.current?.focus({ preventScroll: true });
        }
    }, [topics]);
    return root;
}

export function MobileSettings({
    topics,
    onOpen,
    onBack,
    onNavigate,
    request,
    onRequest,
    onOpenGuide,
}: MobileSettingsProps) {
    const groq = useGroqKey();
    const models = usePhoneModels();
    const voice = useActiveVoice(groq);
    const voiceReady = useVoiceReady(groq.saved === true);
    const root = usePageFocus(topics);
    const scale = useTextScale();
    const openVoice = useCallback(() => {
        onOpen(IS_IPHONE ? "voice" : "privacy");
    }, [onOpen]);
    const showStep = useCallback(
        (step: KeyboardStep) => {
            onOpen(step === "groqKey" ? "privacy" : "setup");
        },
        [onOpen],
    );
    const { setup, busy, run } = useKeyboardSetup(request, onRequest, showStep);
    // Not on a phone, or not answered yet: there is nothing to say about setup.
    const steps = setup && voiceReady !== null ? setupSteps(setup, voiceReady) : [];
    const left = steps.filter((step) => !step.done).length;

    const page: Record<Topic, () => ReactNode> = {
        language: () => (
            <LanguagePage
                onMore={() => {
                    onOpen("moreLanguages");
                }}
            />
        ),
        moreLanguages: () => <MoreLanguagesPage />,
        voice: () => <VoicePage models={models} groq={groq} />,
        recording: () => <RecordingPage />,
        text: () => (
            <TextPage
                formats={!IS_IPHONE || voice === GROQ}
                onDictionary={() => {
                    onNavigate("dictionary");
                }}
                onAppStyles={() => {
                    onOpen("appStyles");
                }}
            />
        ),
        appStyles: () => <AppStylesPage />,
        keyboard: () => (
            <KeyboardPage
                setupValue={
                    steps.length === 0 ? undefined : left === 0 ? "Done" : `${String(left)} left`
                }
                onSetup={() => {
                    onOpen("setup");
                }}
            />
        ),
        setup: () => (
            <KeyboardChecklist
                steps={steps}
                busy={busy}
                run={run}
                onOpenVoice={openVoice}
                onOpenGuide={onOpenGuide}
            />
        ),
        appearance: () => <AppearancePage />,
        privacy: () => (
            <PrivacyPage
                groq={groq}
                onHistory={() => {
                    onNavigate("home");
                }}
            />
        ),
        about: () => <AboutPage onOpenGuide={onOpenGuide} />,
    };

    const topic = topics.at(-1);
    const below = topics.at(-2);
    const style: CSSProperties = { WebkitTextSizeAdjust: `${String(Math.round(scale * 100))}%` };
    return (
        <div
            ref={root}
            className={scale > LARGE_TEXT ? "svm-settings is-large-text" : "svm-settings"}
            tabIndex={-1}
            style={style}
        >
            <div key={topic ?? "home"} className="svm-settings__page">
                {topic === undefined ? (
                    <SettingsHome
                        notice={
                            <SetupNotice
                                steps={steps}
                                busy={busy}
                                run={run}
                                onOpenVoice={openVoice}
                            />
                        }
                        models={models.models}
                        voice={voice}
                        keySaved={groq.saved}
                        onOpen={onOpen}
                    />
                ) : (
                    <SettingsPage
                        title={TOPIC_TITLE[topic]}
                        description={DESCRIPTION[topic]}
                        parent={below === undefined ? "Settings" : TOPIC_TITLE[below]}
                        onBack={onBack}
                    >
                        {page[topic]()}
                    </SettingsPage>
                )}
            </div>
        </div>
    );
}
