// FilePath: apps/mobile/src/features/voice/VoicePicker.tsx
// What transcribes a dictation on iPhone (MB-4): a model on the phone, or Groq with its key.
import { useSettings } from "../../../../../src/app/SettingsContext";
import { GroqKeyField } from "../../../../../src/features/settings/groq/GroqKeyField";
import type { GroqKeyState } from "../../../../../src/features/settings/groq/useGroqKey";
import { useModels } from "../../../../../src/features/settings/models/useModels";
import { ModelList } from "../../../../../src/features/settings/models/VoiceModelList";
import type { ModelInfo, SettingsPatch } from "../../../../../src/lib/api";

export const GROQ = "groq-whisper";
const APPLE_SPEECH = "apple-speech";

function phoneChoice(model: ModelInfo): SettingsPatch {
    return { phoneModel: model.id };
}

/** The model a dictation uses: before any choice, Groq with a saved key, else Apple Speech. */
export function useActiveVoice(groq: GroqKeyState): string {
    const { settings } = useSettings();
    return settings.phoneModel || (groq.saved === true ? GROQ : APPLE_SPEECH);
}

export function VoicePicker({ groq }: { groq: GroqKeyState }) {
    const state = useModels(phoneChoice);
    const active = useActiveVoice(groq);
    return (
        <>
            <ModelList
                state={state}
                models={state.models ?? []}
                label="Voice model"
                activeId={active}
            />
            {active === GROQ && (
                <div className="sv-models-section__key">
                    <GroqKeyField groq={groq} />
                </div>
            )}
        </>
    );
}
