// FilePath: src/features/style/GlobalStyle.tsx
import type { Style } from "../../lib/api";
import { useSettings } from "../../app/SettingsContext";
import "./style.css";

interface StyleOption {
    value: Style;
    title: string;
    caption: string;
}

const OPTIONS: StyleOption[] = [
    { value: "formal", title: "Formal", caption: "Capitals and full punctuation" },
    { value: "casual", title: "Casual", caption: "Capitals, lighter punctuation" },
];

/** One sample sentence; `mark` is punctuation Formal writes and Casual leaves out. */
const SPECIMEN: { text: string; mark?: boolean }[] = [
    { text: "Thanks" },
    { text: ",", mark: true },
    { text: " I’ll send the draft tonight" },
    { text: ".", mark: true },
];

/** The writing style of every dictation without a style of its own, as two sample cards. */
export function GlobalStyle() {
    const { settings, update } = useSettings();
    return (
        <div className="style-options" role="radiogroup" aria-label="Global writing style">
            {OPTIONS.map((option) => {
                const selected = settings.style === option.value;
                return (
                    <button
                        key={option.value}
                        type="button"
                        role="radio"
                        aria-checked={selected}
                        className={`style-option${selected ? " is-selected" : ""}`}
                        onClick={() => {
                            if (!selected) void update({ style: option.value });
                        }}
                    >
                        <span className="style-option__head">
                            <span className="style-option__marker" aria-hidden="true" />
                            <span className="style-option__title">{option.title}</span>
                            <span className="style-option__caption">{option.caption}</span>
                        </span>
                        <span className="style-specimen" aria-hidden="true">
                            {SPECIMEN.map((part) => {
                                if (part.mark !== true) {
                                    return <span key={part.text}>{part.text}</span>;
                                }
                                return option.value === "formal" ? (
                                    <span key={part.text} className="style-specimen__mark">
                                        {part.text}
                                    </span>
                                ) : null;
                            })}
                        </span>
                    </button>
                );
            })}
        </div>
    );
}
