// FilePath: src/features/settings/transcription/TranscriptionSection.tsx
// Settings → Transcription, top to bottom: one line naming what transcribes dictation and
// meetings, where dictation runs (this Mac or Groq), the on-device model (with Groq, the backup
// and the meetings model), the languages it is allowed to detect, the live transcript, and the
// optional model that writes Dictionary names into Parakeet dictations. With Smart Select the
// languages sit inside the Smart Select panel (they decide the model); with a chosen model they
// get their own group.
import { Cloud, Laptop } from "lucide-react";
import { useSettings } from "../../../app/SettingsContext";
import { isLinux } from "../../../lib/platform";
import { SettingRow, SettingsGroup, Toggle } from "../../../ui";
import { GroqTranscriptionGroup } from "../groq/GroqTranscriptionGroup";
import { useModels, type ModelsState } from "../models/useModels";
import { ModelList, VoiceModelList } from "../models/VoiceModelList";
import { engineSummary, onDeviceModelId, SMART_SELECT } from "./engineSummary";
import { LanguagePicker } from "./LanguagePicker";
import { SmartSelectPanel, VoiceModelModeSwitch } from "./SmartSelectPanel";
import { useSmartSelect, type SmartSelectState } from "./useSmartSelect";
import { EngineNotice } from "../engine/EngineNotice";
import { useEngineStatus } from "../engine/useEngineStatus";
import "../common.css";
import "../models/models.css";
import "./engineSummary.css";
import "./smartSelect.css";

const DEVICE = isLinux ? "computer" : "Mac";

/** Names the engine each job really runs on; updates as soon as any of these settings change. */
function EngineSummaryLine({ models, smart }: { models: ModelsState; smart: SmartSelectState }) {
    const { settings } = useSettings();
    const cloud = settings.transcriptionProvider === "groq";
    const id = onDeviceModelId(settings.transcriptionModel, smart.plan);
    const list = models.models;
    const localName =
        id === null || list === null ? null : (list.find((m) => m.id === id)?.name ?? id);
    const Icon = cloud ? Cloud : Laptop;
    return (
        <p className="sv-engine-summary" role="status" aria-live="polite">
            <Icon size={16} className="sv-engine-summary__icon" aria-hidden="true" />
            {engineSummary({
                provider: settings.transcriptionProvider,
                localName,
                smartSelect: settings.transcriptionModel === SMART_SELECT,
                device: DEVICE,
            })}
        </p>
    );
}

/** With Groq the on-device model is not the one dictating, so its group says what it does. */
function OnDeviceModelRole() {
    const { settings } = useSettings();
    if (settings.transcriptionProvider === "groq") {
        return (
            <p className="sv-models-section__intro">
                <strong className="sv-models-section__role">
                    Used as backup and for meetings.
                </strong>{" "}
                Transcribes a dictation when Groq fails or is slow, and every meeting, on this{" "}
                {DEVICE}.
            </p>
        );
    }
    return (
        <p className="sv-models-section__intro">
            Transcribes dictation and meetings on this {DEVICE}. A model downloads once; after that
            it works with no network.
        </p>
    );
}

const LIVE_TITLE = "Live transcript";

/** Streaming is a property of the model that runs, so the note names the model in use. */
function LiveTranscriptRow({ models, smart }: { models: ModelsState; smart: SmartSelectState }) {
    const { settings, update } = useSettings();
    const list = models.models ?? [];
    const activeId = smart.mode === "smart" ? smart.plan?.local : settings.transcriptionModel;
    const active = list.find((m) => m.id === activeId);
    const anyStreams = list.some((m) => m.kind === "transcription" && m.streaming);
    let note: string;
    if (active === undefined) {
        note = "Pick a voice model first.";
    } else if (active.streaming) {
        note = `${active.name} shows words while you talk. The pasted text still comes from the whole recording.`;
    } else if (anyStreams) {
        note = `${active.name} transcribes after you stop. Pick a model marked Live to see words as you speak.`;
    } else {
        note = `${active.name} transcribes after you stop. No voice model here shows words as you speak.`;
    }
    return (
        <SettingRow
            title={LIVE_TITLE}
            description={
                <>
                    Shows the words in the dictation bar and the app while you are still speaking.
                    <p className="sv-inline-note">{note}</p>
                </>
            }
        >
            <Toggle
                label={LIVE_TITLE}
                checked={settings.liveTranscript}
                disabled={active?.streaming !== true}
                onChange={(liveTranscript) => {
                    void update({ liveTranscript });
                }}
            />
        </SettingRow>
    );
}

const BOOSTER_DOWNLOAD_TITLE = "Download it by itself";

/** The booster is the one model Simple Voice fetches without a click, so the row says so. */
function BoosterDownloadRow({ models }: { models: ModelsState }) {
    const { settings, update } = useSettings();
    const sizeMb = (models.models ?? []).find((m) => m.kind === "vocabulary")?.sizeMb ?? null;
    const size = sizeMb === null ? "" : ` (${String(sizeMb)} MB)`;
    return (
        <SettingRow
            title={BOOSTER_DOWNLOAD_TITLE}
            description={`When Parakeet may transcribe and your Dictionary holds a name, Simple Voice downloads this model${size} by itself. Off: it downloads only when you click Download, and a deleted copy stays deleted.`}
        >
            <Toggle
                label={BOOSTER_DOWNLOAD_TITLE}
                checked={settings.boosterAutoDownload}
                onChange={(boosterAutoDownload) => {
                    void update({ boosterAutoDownload });
                }}
            />
        </SettingRow>
    );
}

export function TranscriptionSection() {
    const models = useModels();
    const smart = useSmartSelect(models);
    const engine = useEngineStatus();

    return (
        <>
            <EngineSummaryLine models={models} smart={smart} />

            <GroqTranscriptionGroup />

            <SettingsGroup title="On-device model">
                <OnDeviceModelRole />
                <div className="sv-smart__mode">
                    <VoiceModelModeSwitch mode={smart.mode} onChange={smart.setMode} />
                </div>
                <EngineNotice engine={engine} />
                {smart.mode === "smart" ? (
                    <SmartSelectPanel
                        models={models}
                        plan={smart.plan}
                        planError={smart.planError}
                    />
                ) : (
                    <div className="sv-models-section__flush">
                        <VoiceModelList state={models} />
                    </div>
                )}
            </SettingsGroup>

            {smart.mode === "choose" && (
                <SettingsGroup title="Languages">
                    <LanguagePicker />
                </SettingsGroup>
            )}

            <SettingsGroup title="While you speak">
                <LiveTranscriptRow models={models} smart={smart} />
            </SettingsGroup>

            <SettingsGroup title="Dictionary names">
                <p className="sv-models-section__intro">
                    Names from your Dictionary are always respelled when a voice model writes them
                    close to how you spell them. Parakeet takes no word list, so this small model
                    also checks each Parakeet recording for those names and writes the ones it
                    hears; it adds a fraction of a second after you stop.
                </p>
                <div className="sv-models-section__flush">
                    <ModelList
                        state={models}
                        models={(models.models ?? []).filter((m) => m.kind === "vocabulary")}
                        label="Dictionary names model"
                    />
                </div>
                <BoosterDownloadRow models={models} />
            </SettingsGroup>
        </>
    );
}
