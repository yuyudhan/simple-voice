// FilePath: apps/mobile/src/app/MobileApp.tsx
import { useCallback, useMemo, useState } from "react";
import { Activity, AudioLines, BookA, Settings as Gear, type LucideIcon } from "lucide-react";
import { useSettings } from "../../../../src/app/SettingsContext";
import { ShellContext } from "../../../../src/app/ShellContext";
import { DictionaryPage } from "../../../../src/features/dictionary/DictionaryPage";
import { HistoryPage } from "../../../../src/features/history/HistoryPage";
import { InsightsPage } from "../../../../src/features/insights/InsightsPage";
import { OpenedVocabulary } from "../features/dictionary/OpenedVocabulary";
import { ReadyBanner } from "../features/session/ReadyBanner";
import { useReadySession } from "../features/session/useReadySession";
import { MobileSettings } from "../features/settings/MobileSettings";
import { SetupGuide } from "../features/setup/SetupGuide";
import { useKeyboardRequest } from "../features/setup/useKeyboardRequest";
import { useMobileTheme } from "./useMobileTheme";
import { useNavigation, type Tab } from "./useNavigation";
import { useOnReturn } from "./useOnReturn";

// Same icons as the desktop sidebar, so both apps read the same.
const TABS: { id: Tab; label: string; icon: LucideIcon }[] = [
    { id: "home", label: "History", icon: AudioLines },
    { id: "insights", label: "Insights", icon: Activity },
    { id: "dictionary", label: "Dictionary", icon: BookA },
    { id: "settings", label: "Settings", icon: Gear },
];

export function MobileApp() {
    const { settings } = useSettings();
    useMobileTheme(settings.theme);
    const { tab, topics, scroller, showTab, open, back, navigate } = useNavigation();
    const shell = useMemo(() => ({ navigate }), [navigate]);
    const showDictionary = useCallback(() => {
        showTab("dictionary");
    }, [showTab]);
    // A page that is already open stays: the request opens its own page on top of it.
    const openSettings = useCallback(() => {
        if (tab !== "settings") showTab("settings");
    }, [tab, showTab]);
    const [request, setRequest] = useKeyboardRequest(openSettings);
    // First launch shows the setup guide until it is finished or skipped; Settings reopens it.
    const [guide, setGuide] = useState(false);
    const closeGuide = useCallback(() => {
        setGuide(false);
    }, []);
    const openGuide = useCallback(() => {
        setGuide(true);
    }, []);

    // The keyboard writes history while the app sits in the background, without Tauri events;
    // coming back to the app reloads the open tab so it shows those dictations. Settings stays as
    // it was: a trip to the phone's own settings returns to the same page.
    const [visits, setVisits] = useState(0);
    const countVisit = useCallback(() => {
        setVisits((count) => count + 1);
    }, []);
    useOnReturn(countVisit);

    const { session, turnOff } = useReadySession();

    if (guide || !settings.onboardingComplete) {
        return (
            <>
                <SetupGuide request={request} onRequest={setRequest} onClose={closeGuide} />
                <OpenedVocabulary onImported={showDictionary} />
            </>
        );
    }

    return (
        <ShellContext.Provider value={shell}>
            <div className="svm-shell">
                <main
                    ref={scroller}
                    className="svm-shell__content"
                    key={tab === "settings" ? tab : `${tab}-${String(visits)}`}
                >
                    <ReadyBanner session={session} onTurnOff={turnOff} />
                    {tab === "home" && <HistoryPage />}
                    {tab === "insights" && <InsightsPage />}
                    {tab === "dictionary" && <DictionaryPage />}
                    {tab === "settings" && (
                        <MobileSettings
                            topics={topics}
                            onOpen={open}
                            onBack={back}
                            onNavigate={navigate}
                            request={request}
                            onRequest={setRequest}
                            onOpenGuide={openGuide}
                        />
                    )}
                </main>
                <nav className="svm-tabs" aria-label="Sections">
                    {TABS.map(({ id, label, icon: Icon }) => (
                        <button
                            key={id}
                            type="button"
                            className="svm-tabs__tab"
                            aria-current={tab === id ? "page" : undefined}
                            onClick={() => {
                                showTab(id);
                            }}
                        >
                            <Icon aria-hidden="true" />
                            <span>{label}</span>
                        </button>
                    ))}
                </nav>
                <OpenedVocabulary onImported={showDictionary} />
            </div>
        </ShellContext.Provider>
    );
}
