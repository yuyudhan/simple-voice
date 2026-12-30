// FilePath: src/features/recommendations/progress.ts
import type { ModelProgress, Recommendation } from "../../lib/api";

/** The list with a model's download progress on the recommendations about that model. */
export function withProgress(items: Recommendation[], progress: ModelProgress): Recommendation[] {
    const fraction = progress.status === "downloading" ? progress.fraction : null;
    return items.map((item) =>
        "model" in item.action && item.action.model === progress.id
            ? { ...item, progress: fraction }
            : item,
    );
}
