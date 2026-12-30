// FilePath: src/features/recommendations/RecommendationRow.tsx
import type { Recommendation } from "../../lib/api";
import { Button } from "../../ui/Button";
import { ProgressBar } from "../../ui/ProgressBar";
import "../settings/common.css";
import "./recommendations.css";

interface Props {
    item: Recommendation;
    busy: boolean;
    failure: string | undefined;
    onApply: () => void;
    onDismiss: (forever: boolean) => void;
}

export function RecommendationRow({ item, busy, failure, onApply, onDismiss }: Props) {
    return (
        <article className="sv-recommendation" aria-label={item.title}>
            <h4 className="sv-recommendation__title">{item.title}</h4>
            <p className="sv-recommendation__text">{item.text}</p>
            <p className="sv-inline-note">{item.why}</p>
            {item.progress !== null && (
                <div className="sv-recommendation__progress">
                    <ProgressBar value={item.progress} />
                    <p className="sv-inline-note" role="status">
                        Downloading {Math.round(item.progress * 100)}%
                    </p>
                </div>
            )}
            {failure !== undefined && (
                <p className="sv-inline-error" role="alert">
                    {failure}
                </p>
            )}
            <div className="sv-recommendation__actions">
                {item.progress === null && (
                    <Button size="sm" variant="secondary" loading={busy} onClick={onApply}>
                        {item.button}
                    </Button>
                )}
                <Button
                    size="sm"
                    variant="ghost"
                    onClick={() => {
                        onDismiss(false);
                    }}
                >
                    Not now
                </Button>
                <Button
                    size="sm"
                    variant="ghost"
                    onClick={() => {
                        onDismiss(true);
                    }}
                >
                    Don&apos;t show again
                </Button>
            </div>
        </article>
    );
}
