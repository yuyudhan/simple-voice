// FilePath: src/features/recommendations/RecommendationsProvider.tsx
// Keeps the settings pages' recommendations current. What fits depends on settings, models and
// the engine, so the list is read again when any of them changes, but never while a dictation
// runs: nothing on screen moves until it is over.
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useShell } from "../../app/ShellContext";
import {
    api,
    errorMessage,
    events,
    type DictationPhase,
    type ModelProgress,
    type Recommendation,
} from "../../lib/api";
import { useTauriEvent } from "../../lib/useTauriEvent";
import { useToast } from "../../ui";
import { withProgress } from "./progress";
import { RecommendationsContext } from "./RecommendationsContext";

const DICTATING: readonly DictationPhase[] = ["recording", "transcribing", "formatting"];

export function RecommendationsProvider({ children }: { children: ReactNode }) {
    const { navigate } = useShell();
    const { toast } = useToast();
    const [items, setItems] = useState<Recommendation[]>([]);
    const [busy, setBusy] = useState<string | null>(null);
    const [failures, setFailures] = useState<Partial<Record<string, string>>>({});
    const dictating = useRef(false);
    const stale = useRef(false);
    const latest = useRef(0);

    const refresh = useCallback(() => {
        if (dictating.current) {
            stale.current = true;
            return;
        }
        // Reads can overlap; only the newest one describes the present.
        latest.current += 1;
        const read = latest.current;
        api.listRecommendations().then(
            (next) => {
                if (read !== latest.current) return;
                if (dictating.current) stale.current = true;
                else setItems(next);
            },
            (error: unknown) => {
                // Suggestions are extra: without them the settings work as before.
                console.warn("Could not read the recommendations", error);
            },
        );
    }, []);

    useEffect(refresh, [refresh]);
    useTauriEvent(events.recommendationsChanged, refresh);
    useTauriEvent(events.settingsChanged, refresh);
    useTauriEvent(events.modelsChanged, refresh);
    useTauriEvent(events.engineStatus, refresh);
    useTauriEvent(events.dictationState, ({ phase }) => {
        dictating.current = DICTATING.includes(phase);
        if (!dictating.current && stale.current) {
            stale.current = false;
            refresh();
        }
    });
    useTauriEvent(events.modelProgress, (progress: ModelProgress) => {
        setItems((current) => withProgress(current, progress));
        if (progress.status !== "failed") return;
        const failed = items.find(
            ({ action }) => "model" in action && action.model === progress.id,
        );
        if (failed) {
            const message = progress.message ?? "Download failed.";
            setFailures((current) => ({ ...current, [failed.id]: message }));
        }
    });

    const apply = useCallback(
        async (item: Recommendation) => {
            if (item.action.type === "open_page") {
                navigate(item.action.page);
                return;
            }
            setBusy(item.id);
            setFailures((current) => ({ ...current, [item.id]: undefined }));
            try {
                await api.applyRecommendation(item.id);
            } catch (error) {
                const message = errorMessage(error);
                setFailures((current) => ({ ...current, [item.id]: message }));
            }
            setBusy(null);
            refresh();
        },
        [navigate, refresh],
    );

    const dismiss = useCallback(
        async (item: Recommendation, forever: boolean) => {
            try {
                await api.dismissRecommendation(item.id, forever);
            } catch (error) {
                toast(errorMessage(error), "danger");
            }
        },
        [toast],
    );

    const value = useMemo(
        () => ({ items, busy, failures, apply, dismiss }),
        [items, busy, failures, apply, dismiss],
    );
    return <RecommendationsContext value={value}>{children}</RecommendationsContext>;
}
