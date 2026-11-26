// FilePath: src/features/settings/groq/groqCard.test.ts
// Groq is one card in the voice model list, beside Parakeet, Whisper, Hinglish and Apple
// Speech, not a separate section of the Transcription page (T934, the user: "the Groq option
// should also be with the other options"). Picking an on-device model switches Groq off, so
// exactly one card is the one dictation uses.
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const SETTINGS = import.meta.dir.replace(/\/groq$/, "");

describe("Groq card", () => {
    test("the voice model list ends with the Groq card", () => {
        const list = readFileSync(join(SETTINGS, "models/VoiceModelList.tsx"), "utf8");
        expect(list).toContain("<GroqModelCard />");
    });

    test("the Transcription page has no separate cloud section", () => {
        const page = readFileSync(join(SETTINGS, "transcription/TranscriptionSection.tsx"), "utf8");
        expect(page).not.toContain("GroqTranscriptionGroup");
        expect(page).not.toContain("Cloud transcription");
    });

    test("choosing an on-device voice model stops Groq transcribing", () => {
        const models = readFileSync(join(SETTINGS, "models/useModels.ts"), "utf8");
        expect(models).toContain(
            '{ transcriptionModel: model.id, transcriptionProvider: "local" }',
        );
    });
});
