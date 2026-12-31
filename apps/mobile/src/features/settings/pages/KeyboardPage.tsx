// FilePath: apps/mobile/src/features/settings/pages/KeyboardPage.tsx
import { useSettings } from "../../../../../../src/app/SettingsContext";
import type { KeyboardStyle } from "../../../../../../src/lib/api";
import {
    Segmented,
    SettingRow,
    SettingsGroup,
    Toggle,
    type SegmentedOption,
} from "../../../../../../src/ui";
import { IS_IPHONE } from "../../../app/device";
import { LinkRow } from "../LinkRow";
import { TOPIC_TITLE } from "../topics";

const SIZE_OPTIONS: SegmentedOption<KeyboardStyle>[] = [
    { value: "compact", label: "Compact" },
    { value: "full", label: "Full" },
];

interface KeyboardPageProps {
    /** Where setup stands; undefined while the phone has not answered. */
    setupValue: string | undefined;
    onSetup: () => void;
}

export function KeyboardPage({ setupValue, onSetup }: KeyboardPageProps) {
    const { settings, update } = useSettings();
    return (
        <>
            <SettingsGroup title="Keys">
                {IS_IPHONE ? (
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
                ) : (
                    <SettingRow
                        title="Keyboard size"
                        description="Compact is one short bar with the mic and a cancel button. Full adds the letter keys."
                    >
                        <Segmented
                            label="Keyboard size"
                            value={settings.keyboardStyle}
                            options={SIZE_OPTIONS}
                            onChange={(keyboardStyle) => {
                                void update({ keyboardStyle });
                            }}
                        />
                    </SettingRow>
                )}
                <SettingRow
                    title="Haptic feedback"
                    description={
                        IS_IPHONE
                            ? "A light tap for every key, and a firmer one when recording starts and stops. Needs Full Access, and System Haptics on in the iPhone's Settings."
                            : "A light tap for every key, and a firmer one when recording starts and stops. Follows your phone's own touch feedback setting."
                    }
                >
                    <Toggle
                        label="Haptic feedback"
                        checked={settings.keyboardHaptics}
                        onChange={(keyboardHaptics) => {
                            void update({ keyboardHaptics });
                        }}
                    />
                </SettingRow>
            </SettingsGroup>
            <SettingsGroup title="On this phone">
                <LinkRow
                    title={TOPIC_TITLE.setup}
                    value={setupValue}
                    topic="setup"
                    onClick={onSetup}
                />
            </SettingsGroup>
        </>
    );
}
