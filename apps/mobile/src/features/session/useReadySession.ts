// FilePath: apps/mobile/src/features/session/useReadySession.ts
import { invoke } from "@tauri-apps/api/core";
import { useCallback, useEffect, useState } from "react";
import { IS_IPHONE } from "../../app/device";

/** The session that lets the keyboard record without opening the app (MB-7). */
export interface ReadySession {
    /** Milliseconds since 1970; null when the keyboard cannot record right now. */
    until: number | null;
    /** Only the user ends it. */
    untilStopped: boolean;
    /** The keyboard opened the app this time, so the user wants to go back. */
    openedByKeyboard: boolean;
    /** Why the microphone did not start. */
    problem: string | null;
}

// The session starts a moment after the app opens and ends by itself, without Tauri events.
const POLL_MS = 1500;

function same(a: ReadySession | null, b: ReadySession): boolean {
    return (
        a !== null &&
        a.until === b.until &&
        a.untilStopped === b.untilStopped &&
        a.openedByKeyboard === b.openedByKeyboard &&
        a.problem === b.problem
    );
}

/** The session as the iPhone reports it while the app is on screen, and a way to end it. */
export function useReadySession(): { session: ReadySession | null; turnOff: () => void } {
    const [session, setSession] = useState<ReadySession | null>(null);
    const read = useCallback(() => {
        if (!IS_IPHONE || document.visibilityState !== "visible") return;
        invoke<ReadySession>("get_ready_session")
            .then((next) => {
                setSession((current) => (same(current, next) ? current : next));
            })
            .catch(() => {
                setSession(null);
            });
    }, []);
    useEffect(() => {
        if (!IS_IPHONE) return;
        read();
        const timer = window.setInterval(read, POLL_MS);
        document.addEventListener("visibilitychange", read);
        return () => {
            window.clearInterval(timer);
            document.removeEventListener("visibilitychange", read);
        };
    }, [read]);
    const turnOff = useCallback(() => {
        void invoke<null>("end_ready_session")
            .catch(() => undefined)
            .finally(read);
    }, [read]);
    return { session, turnOff };
}
