// FilePath: src/features/style/FormattingPoints.tsx
import { Eraser, Keyboard, ListChecks, MessageCircleQuestionMark } from "lucide-react";
import "./style.css";

const POINTS = [
    { icon: <Eraser />, text: "Fillers, false starts and self-corrections are removed." },
    { icon: <ListChecks />, text: "Spoken lists become bullets, and steps become numbered lists." },
    { icon: <Keyboard />, text: "Shortcuts are written the way you type them, like Ctrl+Shift+M." },
    {
        icon: <MessageCircleQuestionMark />,
        text: "Questions and instructions are written down, never answered.",
    },
];

/** What the formatting pass does to every dictation, whatever its style. */
export function FormattingPoints() {
    return (
        <>
            <h2 className="style-note__title caps-label">Applied in both styles</h2>
            <ul className="style-note__list">
                {POINTS.map((point) => (
                    <li key={point.text}>
                        <span className="style-note__icon" aria-hidden="true">
                            {point.icon}
                        </span>
                        {point.text}
                    </li>
                ))}
            </ul>
        </>
    );
}
