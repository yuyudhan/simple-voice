// FilePath: apps/mobile/src/app/useNavigation.ts
// Where the phone app is: a tab, and in Settings the pages opened on top of its first page. Each
// opened page is one browser history entry (its state is the depth), so Android's back button
// closes a page instead of the app.
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { Page } from "../../../../src/app/ShellContext";
import { IS_IPHONE } from "./device";

export type Tab = "home" | "insights" | "dictionary" | "settings";

export type Topic =
    | "language"
    | "moreLanguages"
    | "voice"
    | "recording"
    | "text"
    | "appStyles"
    | "keyboard"
    | "setup"
    | "appearance"
    | "privacy"
    | "about";

/** The phone page that holds what a desktop page does; null is the first Settings page. */
const TOPIC_FOR: Record<Exclude<Page, Tab>, Topic | null> = {
    dictation: IS_IPHONE ? "recording" : "keyboard",
    transcription: IS_IPHONE ? "voice" : "privacy",
    formatting: "text",
    style: "text",
    app: "appearance",
    privacy: "privacy",
    snippets: null,
    meetings: null,
};

interface Place {
    tab: Tab;
    topics: Topic[];
}

function depthNow(): number {
    const state: unknown = window.history.state;
    return typeof state === "number" ? state : 0;
}

export function useNavigation() {
    const [{ tab, topics }, setPlace] = useState<Place>({ tab: "home", topics: [] });
    const scroller = useRef<HTMLElement>(null);
    /** Scroll position of each page below the open one, by depth. */
    const scrolls = useRef<number[]>([]);
    const depth = topics.length;

    useEffect(() => {
        // A reloaded web view keeps its history entry, but starts on the first page.
        window.history.replaceState(0, "");
        const onPop = () => {
            const left = depthNow();
            setPlace((place) =>
                left < place.topics.length
                    ? { ...place, topics: place.topics.slice(0, left) }
                    : place,
            );
        };
        window.addEventListener("popstate", onPop);
        return () => {
            window.removeEventListener("popstate", onPop);
        };
    }, []);

    useLayoutEffect(() => {
        if (scroller.current) scroller.current.scrollTop = scrolls.current[depth] ?? 0;
        scrolls.current.length = depth;
    }, [depth]);

    /** Shows a tab from its start; for Settings that is the first page. */
    const showTab = useCallback(
        (next: Tab) => {
            if (depth > 0) window.history.go(-depth);
            scrolls.current = [];
            setPlace({ tab: next, topics: [] });
        },
        [depth],
    );

    const open = useCallback(
        (topic: Topic) => {
            if (topics.at(-1) === topic) return;
            if (tab === "settings") scrolls.current[depth] = scroller.current?.scrollTop ?? 0;
            window.history.pushState(depth + 1, "");
            setPlace({ tab: "settings", topics: [...topics, topic] });
        },
        [tab, topics, depth],
    );

    const back = useCallback(() => {
        window.history.back();
    }, []);

    const navigate = useCallback(
        (page: Page) => {
            if (page === "home" || page === "insights" || page === "dictionary") {
                showTab(page);
                return;
            }
            const topic = TOPIC_FOR[page];
            if (topic === null) showTab("settings");
            else open(topic);
        },
        [showTab, open],
    );

    return { tab, topics, scroller, showTab, open, back, navigate };
}
