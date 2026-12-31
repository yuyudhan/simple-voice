// FilePath: apps/mobile/src/features/settings/pages/PrivacyPage.tsx
import { GroqKeyField } from "../../../../../../src/features/settings/groq/GroqKeyField";
import type { GroqKeyState } from "../../../../../../src/features/settings/groq/useGroqKey";
import { SettingsGroup } from "../../../../../../src/ui";
import { IS_IPHONE } from "../../../app/device";
import { LinkRow } from "../LinkRow";

const WHERE_IT_GOES = IS_IPHONE
    ? "Voice models on this iPhone work without internet or a key, and nothing you say leaves it. With Groq as the voice model, your recording and its text go to Groq under your own key."
    : "The keyboard sends what you say to Groq to transcribe and format it. One key does both.";

interface PrivacyPageProps {
    groq: GroqKeyState;
    onHistory: () => void;
}

export function PrivacyPage({ groq, onHistory }: PrivacyPageProps) {
    return (
        <>
            <p className="sv-inline-note">{WHERE_IT_GOES}</p>
            <GroqKeyField groq={groq} />
            <SettingsGroup title="Your dictations">
                <LinkRow title="History" value="Only on this phone" onClick={onHistory} />
            </SettingsGroup>
        </>
    );
}
