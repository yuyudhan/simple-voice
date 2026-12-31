// FilePath: apps/mobile/src/features/settings/LinkRow.tsx
import { ChevronRight, ExternalLink, type LucideIcon } from "lucide-react";
import type { Topic } from "../../app/useNavigation";

interface LinkRowProps {
    title: string;
    /** What is set now. */
    value?: string;
    icon?: LucideIcon;
    /** The settings page the row opens; it gets the focus back when that page closes. */
    topic?: Topic;
    /** Leaves the app for a web page. */
    external?: boolean;
    onClick: () => void;
}

/** A settings row that opens something: icon, name, today's value and an arrow. */
export function LinkRow({ title, value, icon: Icon, topic, external, onClick }: LinkRowProps) {
    const Arrow = external === true ? ExternalLink : ChevronRight;
    return (
        <button
            type="button"
            className="svm-row"
            data-topic={topic}
            aria-label={value ? `${title}, ${value}` : title}
            onClick={onClick}
        >
            {Icon && <Icon className="svm-row__icon" aria-hidden="true" />}
            <span className="svm-row__text">
                <span className="svm-row__title">{title}</span>
                {value && <span className="svm-row__value">{value}</span>}
            </span>
            <Arrow className="svm-row__arrow" aria-hidden="true" />
        </button>
    );
}
