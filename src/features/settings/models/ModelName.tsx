// FilePath: src/features/settings/models/ModelName.tsx
// A model's name in the picker with the badges that set it apart from the others.
import type { ModelInfo } from "../../../lib/api";
import { Badge } from "../../../ui/Badge";
import { useIsRecommended } from "../../recommendations/RecommendationsContext";

export function ModelName({ model }: { model: ModelInfo }) {
    const recommended = useIsRecommended(model.id);
    return (
        <span className="sv-model__name">
            {model.name}
            {recommended && (
                <Badge tone="success" title="Suggested for you; see Recommended for you above">
                    Recommended
                </Badge>
            )}
            {model.streaming && (
                <Badge tone="accent" title="Shows words while you are still speaking">
                    Live
                </Badge>
            )}
        </span>
    );
}
