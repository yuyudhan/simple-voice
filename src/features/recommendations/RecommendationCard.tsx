// FilePath: src/features/recommendations/RecommendationCard.tsx
// "Recommended for you" at the top of the settings pages, the model picker's included. Absent
// when there is nothing to suggest. Each suggestion has one button that does it.
import { SettingsGroup } from "../../ui/Card";
import { useRecommendations } from "./RecommendationsContext";
import { RecommendationRow } from "./RecommendationRow";

export function RecommendationCard() {
    const state = useRecommendations();
    if (state === null || state.items.length === 0) return null;
    return (
        <SettingsGroup title="Recommended for you">
            {state.items.map((item) => (
                <RecommendationRow
                    key={item.id}
                    item={item}
                    busy={state.busy === item.id}
                    failure={state.failures[item.id]}
                    onApply={() => {
                        void state.apply(item);
                    }}
                    onDismiss={(forever) => {
                        void state.dismiss(item, forever);
                    }}
                />
            ))}
        </SettingsGroup>
    );
}
