// FilePath: apps/mobile/src/features/settings/pages/RecordingPage.tsx
import { useSettings } from "../../../../../../src/app/SettingsContext";
import {
    Select,
    SettingRow,
    SettingsGroup,
    Toggle,
    type SelectOption,
} from "../../../../../../src/ui";

const READY_OPTIONS: SelectOption<string>[] = [
    { value: "5", label: "5 minutes" },
    { value: "15", label: "15 minutes" },
    { value: "60", label: "1 hour" },
    { value: "0", label: "Until I turn it off" },
];

export function readyLabel(minutes: number): string {
    const value = String(minutes);
    return READY_OPTIONS.find((option) => option.value === value)?.label ?? `${value} minutes`;
}

/** The choices, and a length chosen when the list had others. */
function readyOptions(minutes: number): SelectOption<string>[] {
    const value = String(minutes);
    if (READY_OPTIONS.some((option) => option.value === value)) return READY_OPTIONS;
    return [{ value, label: readyLabel(minutes) }, ...READY_OPTIONS];
}

/** iPhone: how long the mic stays at hand, and what shows while speaking. */
export function RecordingPage() {
    const { settings, update } = useSettings();
    return (
        <>
            <SettingsGroup title="Microphone">
                <SettingRow
                    title="Stay ready for"
                    description="After a dictation, the keyboard’s mic works this long without opening Simple Voice. iOS shows its orange dot, but nothing is recorded until you tap the mic. Longer uses more battery."
                >
                    <Select
                        ariaLabel="Stay ready for"
                        value={String(settings.sessionMinutes)}
                        options={readyOptions(settings.sessionMinutes)}
                        onChange={(value) => {
                            void update({ sessionMinutes: Number(value) });
                        }}
                    />
                </SettingRow>
            </SettingsGroup>
            <SettingsGroup title="While you speak">
                <SettingRow
                    title="Live transcript"
                    description="Shows your words on the keyboard’s bar with Apple Speech, Fluid Speech Pico and Parakeet. The text typed at the end comes from the whole recording."
                >
                    <Toggle
                        label="Live transcript"
                        checked={settings.liveTranscript}
                        onChange={(liveTranscript) => {
                            void update({ liveTranscript });
                        }}
                    />
                </SettingRow>
            </SettingsGroup>
        </>
    );
}
