// FilePath: apps/mobile/src/features/settings/pages/TextPage.tsx
import { useSettings } from "../../../../../../src/app/SettingsContext";
import { FormattingPoints } from "../../../../../../src/features/style/FormattingPoints";
import { GlobalStyle } from "../../../../../../src/features/style/GlobalStyle";
import { StyleOverrides } from "../../../../../../src/features/style/StyleOverrides";
import { Card, SettingsGroup } from "../../../../../../src/ui";
import { IS_IPHONE } from "../../../app/device";
import { LinkRow } from "../LinkRow";
import { count, TOPIC_TITLE } from "../topics";

interface TextPageProps {
    /** Groq transcribes, so it also formats; a model on the phone gets the rules only. */
    formats: boolean;
    onDictionary: () => void;
    onAppStyles: () => void;
}

/** How dictated text is written down. */
export function TextPage({ formats, onDictionary, onAppStyles }: TextPageProps) {
    const { settings } = useSettings();
    const own = Object.keys(settings.categoryStyles).length + settings.appStyles.length;
    return (
        <>
            <section>
                <h2 className="svm-label caps-label">Writing style</h2>
                <GlobalStyle />
            </section>
            <SettingsGroup title="Words and names">
                <LinkRow title="Dictionary" onClick={onDictionary} />
            </SettingsGroup>
            {formats ? (
                <Card className="style-note">
                    <FormattingPoints />
                </Card>
            ) : (
                <p className="sv-inline-note">
                    Your voice model runs on this iPhone, so text gets the rules only: your
                    dictionary, capitals and spacing. Groq also removes fillers and makes lists.
                </p>
            )}
            <SettingsGroup title="Advanced">
                <LinkRow
                    title={TOPIC_TITLE.appStyles}
                    value={own === 0 ? "None" : count(own, "style", "styles")}
                    topic="appStyles"
                    onClick={onAppStyles}
                />
            </SettingsGroup>
        </>
    );
}

export function AppStylesPage() {
    return (
        <>
            {IS_IPHONE && (
                <p className="sv-inline-note">
                    An iPhone does not tell a keyboard which app it is in, so dictations here use
                    your one writing style.
                </p>
            )}
            <StyleOverrides />
        </>
    );
}
