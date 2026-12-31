// FilePath: apps/mobile/src/features/session/ReadyBanner.tsx
import { CircleAlert } from "lucide-react";
import { Button } from "../../../../../src/ui";
import type { ReadySession } from "./useReadySession";
import "../../../../../src/features/health/health.css";
import "./ReadyBanner.css";

function clock(until: number): string {
    return new Date(until).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
}

/** Above every tab while the microphone is ready for the keyboard: until when, the way back to the
 *  app the user came from, and one tap to turn it off. */
export function ReadyBanner({
    session,
    onTurnOff,
}: {
    session: ReadySession | null;
    onTurnOff: () => void;
}) {
    if (session === null) return null;
    const { until, untilStopped, openedByKeyboard, problem } = session;
    if (until === null) {
        if (problem === null || !openedByKeyboard) return null;
        return (
            <div
                className="svm-ready-problem sv-health-banner sv-health-banner--danger"
                role="alert"
            >
                <CircleAlert size={16} className="sv-health-banner__icon" aria-hidden="true" />
                <p className="sv-health-banner__text">
                    <strong>The microphone did not start.</strong> {problem}
                </p>
            </div>
        );
    }
    return (
        <section className="svm-ready" role="status">
            <p className="svm-ready__title">
                {openedByKeyboard ? "Ready. Go back and tap the mic." : "Ready for the keyboard"}
            </p>
            {openedByKeyboard && (
                <p className="svm-ready__text">
                    Tap ◀ at the top left of the screen, or swipe right along the bottom edge.
                </p>
            )}
            <div className="svm-ready__foot">
                <p className="svm-ready__text">
                    {untilStopped ? "Until you turn it off" : `Until ${clock(until)}`} the mic works
                    without opening this app. iOS shows its orange dot; nothing is recorded until
                    you tap the mic.
                </p>
                <Button size="sm" onClick={onTurnOff}>
                    Turn off
                </Button>
            </div>
        </section>
    );
}
