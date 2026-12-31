// FilePath: apps/mobile/src/features/settings/pages/AppearancePage.tsx
import { Monitor, Moon, Sun } from "lucide-react";
import { useSettings } from "../../../../../../src/app/SettingsContext";
import type { Theme } from "../../../../../../src/lib/api";
import {
    Segmented,
    SettingRow,
    SettingsGroup,
    type SegmentedOption,
} from "../../../../../../src/ui";

const THEME_OPTIONS: SegmentedOption<Theme>[] = [
    { value: "system", label: "System", icon: <Monitor /> },
    { value: "light", label: "Light", icon: <Sun /> },
    { value: "dark", label: "Dark", icon: <Moon /> },
];

export function AppearancePage() {
    const { settings, update } = useSettings();
    return (
        <SettingsGroup>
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
    );
}
