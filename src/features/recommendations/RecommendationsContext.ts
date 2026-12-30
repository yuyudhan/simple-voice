// FilePath: src/features/recommendations/RecommendationsContext.ts
import { createContext, useContext } from "react";
import type { Recommendation } from "../../lib/api";

export interface RecommendationsState {
    items: Recommendation[];
    /** Id of the recommendation whose button is being carried out. */
    busy: string | null;
    /** Why the last action failed, by recommendation id. */
    failures: Partial<Record<string, string>>;
    apply: (item: Recommendation) => Promise<void>;
    dismiss: (item: Recommendation, forever: boolean) => Promise<void>;
}

export const RecommendationsContext = createContext<RecommendationsState | null>(null);

/** Null outside the settings pages, where nothing is recommended. */
export function useRecommendations(): RecommendationsState | null {
    return useContext(RecommendationsContext);
}

/** Whether a shown recommendation is about this model, for its badge in the model picker. */
export function useIsRecommended(model: string): boolean {
    const items = useRecommendations()?.items ?? [];
    return items.some(
        ({ action }) =>
            (action.type === "use_model" || action.type === "download_model") &&
            action.model === model,
    );
}
