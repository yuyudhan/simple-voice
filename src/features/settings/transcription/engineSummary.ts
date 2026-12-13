// FilePath: src/features/settings/transcription/engineSummary.ts
// The one-line answer to "what transcribes my speech?" shown at the top of Settings →
// Transcription. Groq, when on, takes every dictation; the on-device model is then only its
// backup and still transcribes every meeting (G-3), so the line names both roles.
import type { SmartSelectPlan, TranscriptionProvider } from "../../../lib/api/types";

/** The `transcriptionModel` value that lets Smart Select pick the on-device model. */
export const SMART_SELECT = "smart-select";

export interface EngineSummaryInput {
    provider: TranscriptionProvider;
    /** Display name of the on-device model in use; null while it is not known yet. */
    localName: string | null;
    /** Smart Select picked the on-device model. */
    smartSelect: boolean;
    /** What the user calls the machine: "Mac", or "computer" on Linux. */
    device: string;
}

/** The on-device model id that runs: the chosen one, or Smart Select's current local pick. */
export function onDeviceModelId(
    transcriptionModel: string,
    plan: SmartSelectPlan | null,
): string | null {
    if (transcriptionModel !== SMART_SELECT) return transcriptionModel;
    return plan?.local ?? null;
}

export function engineSummary({
    provider,
    localName,
    smartSelect,
    device,
}: EngineSummaryInput): string {
    const name = localName ?? "the on-device model";
    const local = smartSelect && localName !== null ? `${name} (Smart Select)` : name;
    if (provider === "groq") {
        return `Dictation: Groq (cloud) → backup: ${local} · Meetings: ${local}`;
    }
    return `Dictation and meetings: ${local}, on this ${device}`;
}
