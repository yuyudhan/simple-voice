// FilePath: apps/mobile/src/features/settings/pages/VoicePage.tsx
import { useSettings } from "../../../../../../src/app/SettingsContext";
import type { GroqKeyState } from "../../../../../../src/features/settings/groq/useGroqKey";
import type { ModelsState } from "../../../../../../src/features/settings/models/useModels";
import { SettingRow, SettingsGroup, Toggle } from "../../../../../../src/ui";
import { GROQ, useActiveVoice, VoicePicker } from "../../voice/VoicePicker";

interface VoicePageProps {
    models: ModelsState;
    groq: GroqKeyState;
}

/** iPhone: which model transcribes, with its download, size and, for Groq, the key it needs. */
export function VoicePage({ models, groq }: VoicePageProps) {
    const { settings, update } = useSettings();
    const voice = useActiveVoice(groq);
    return (
        <>
            <VoicePicker models={models} groq={groq} />
            {voice === GROQ && (
                <SettingsGroup title="Advanced">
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
                </SettingsGroup>
            )}
        </>
    );
}
