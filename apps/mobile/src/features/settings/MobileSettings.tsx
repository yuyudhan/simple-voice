// FilePath: apps/mobile/src/features/settings/MobileSettings.tsx
import { Monitor, Moon, Sun } from "lucide-react";
import { useSettings } from "../../../../../src/app/SettingsContext";
import { GroqKeyField } from "../../../../../src/features/settings/groq/GroqKeyField";
import { useGroqKey } from "../../../../../src/features/settings/groq/useGroqKey";
import { StylePage } from "../../../../../src/features/style/StylePage";
import type { KeyboardStyle, Theme } from "../../../../../src/lib/api";
import {
    Segmented,
    Select,
    SettingRow,
    SettingsGroup,
    Toggle,
    type SegmentedOption,
    type SelectOption,
} from "../../../../../src/ui";
import "../../../../../src/features/settings/models/models.css";
import { KeyboardSetupGroup } from "../setup/KeyboardSetupGroup";
import type { KeyboardRequest } from "../setup/setupApi";
import { GROQ, useActiveVoice, VoicePicker } from "../voice/VoicePicker";

const THEME_OPTIONS: SegmentedOption<Theme>[] = [
    { value: "system", label: "System", icon: <Monitor /> },
    { value: "light", label: "Light", icon: <Sun /> },
    { value: "dark", label: "Dark", icon: <Moon /> },
];

const KEYBOARD_OPTIONS: SegmentedOption<KeyboardStyle>[] = [
    { value: "compact", label: "Compact" },
    { value: "full", label: "Full" },
];

const SESSION_OPTIONS: SelectOption<string>[] = [5, 10, 15, 30, 60].map((minutes) => ({
    value: String(minutes),
    label: `${String(minutes)} minutes`,
}));

/** Only the iPhone runs voice models itself, and only its keyboard needs a session. */
const IS_IPHONE = /iPhone|iPad|iPod/.test(navigator.userAgent);
/** Its keyboard still opens in the chosen size; the iPhone one has a button for that. */
const IS_ANDROID = navigator.userAgent.includes("Android");

/** Keyboard setup, Style (shared with the desktop app), the voice model, keyboard size and appearance. */
export function MobileSettings({
    request,
    onRequest,
    onOpenGuide,
}: {
    request: KeyboardRequest | null;
    onRequest: (next: KeyboardRequest | null) => void;
    onOpenGuide: () => void;
}) {
    const { settings, update } = useSettings();
    const groq = useGroqKey();
    const voice = useActiveVoice(groq);
    return (
        <>
            <KeyboardSetupGroup request={request} onRequest={onRequest} onOpenGuide={onOpenGuide} />
            <div className="svm-settings__group" id="svm-voice">
                <SettingsGroup title="Voice">
                    {!IS_IPHONE && (
                        <>
                            <SettingRow
                                title="Groq"
                                description="The Simple Voice keyboard sends what you say to Groq to transcribe and format it. One key does both."
                            />
                            <div className="sv-models-section__key">
                                <GroqKeyField groq={groq} />
                            </div>
                        </>
                    )}
                    {IS_IPHONE && (
                        <>
                            <SettingRow
                                title="Voice model"
                                description="Models on this iPhone work without internet or a key, and nothing you say leaves it. Groq also formats the text with AI."
                            />
                            <VoicePicker groq={groq} />
                            {voice === GROQ && (
                                <SettingRow
                                    title="Apple Speech when offline"
                                    description="Without internet, transcribe on this iPhone. Text gets the rules only, no AI formatting."
                                >
                                    <Toggle
                                        label="Apple Speech when offline"
                                        checked={settings.appleSpeechOffline}
                                        onChange={(appleSpeechOffline) => {
                                            void update({ appleSpeechOffline });
                                        }}
                                    />
                                </SettingRow>
                            )}
                            <SettingRow
                                title="Session length"
                                description="The keyboard can't use the microphone, so Simple Voice keeps it ready this long after your last dictation."
                            >
                                <Select
                                    value={String(settings.sessionMinutes)}
                                    options={SESSION_OPTIONS}
                                    onChange={(value) => {
                                        void update({ sessionMinutes: Number(value) });
                                    }}
                                />
                            </SettingRow>
                        </>
                    )}
                </SettingsGroup>
            </div>
            <StylePage />
            <div className="svm-settings__group">
                <SettingsGroup title="Keyboard">
                    {IS_ANDROID ? (
                        <SettingRow
                            title="Keyboard size"
                            description="Compact is one short bar: the mic to dictate and a cancel button, so the app you type in keeps most of the screen. Full adds the letter keys."
                        >
                            <Segmented
                                label="Keyboard size"
                                value={settings.keyboardStyle}
                                options={KEYBOARD_OPTIONS}
                                onChange={(keyboardStyle) => {
                                    void update({ keyboardStyle });
                                }}
                            />
                        </SettingRow>
                    ) : (
                        <SettingRow
                            title="Full keyboard"
                            description="A button on the voice bar opens the letter keys, for English or for developers, and folds them away. Off keeps only the voice bar."
                        >
                            <Toggle
                                label="Full keyboard"
                                checked={settings.fullKeyboard}
                                onChange={(fullKeyboard) => {
                                    void update({ fullKeyboard });
                                }}
                            />
                        </SettingRow>
                    )}
                </SettingsGroup>
            </div>
            <div className="svm-settings__group">
                <SettingsGroup title="Appearance">
                    <SettingRow title="Theme" description="System follows your phone's appearance.">
                        <Segmented
                            label="Theme"
                            value={settings.theme}
                            options={THEME_OPTIONS}
                            onChange={(theme) => {
                                void update({ theme });
                            }}
                        />
                    </SettingRow>
                </SettingsGroup>
            </div>
        </>
    );
}
