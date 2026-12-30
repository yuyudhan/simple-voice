// FilePath: src/lib/api/recommendations.ts
// A suggestion from the published recommendations file, already checked and matched by the
// backend (`sv-recommend`). Text comes from the file; the button's label comes from the app.
import type { Page } from "../../app/ShellContext";

export type RecommendationAction =
    | { type: "use_model"; model: string }
    | { type: "download_model"; model: string }
    | { type: "change_setting"; setting: string; value: unknown }
    | { type: "open_page"; page: Page }
    | { type: "open_link"; url: string };

export interface Recommendation {
    id: string;
    title: string;
    text: string;
    /** The reason, with the measurement behind it. */
    why: string;
    button: string;
    action: RecommendationAction;
    /** Download fraction while the action's model is on its way. */
    progress: number | null;
}
