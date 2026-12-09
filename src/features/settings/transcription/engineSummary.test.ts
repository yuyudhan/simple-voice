// FilePath: src/features/settings/transcription/engineSummary.test.ts
// The status line at the top of Settings → Transcription must name the engine that really
// transcribes: with Groq on, Groq takes dictation and the on-device model is only its backup and
// the meetings model, however prominently that model is selected below (T926).
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import { engineSummary, onDeviceModelId } from "./engineSummary";

describe("engine summary", () => {
    test("Groq on: Groq dictates, the on-device model backs it up and runs meetings", () => {
        expect(
            engineSummary({
                provider: "groq",
                localName: "Indic (Hinglish)",
                smartSelect: false,
                device: "Mac",
            }),
        ).toBe("Dictation: Groq (cloud) → backup: Indic (Hinglish) · Meetings: Indic (Hinglish)");
    });

    test("Groq off: the on-device model runs dictation and meetings", () => {
        expect(
            engineSummary({
                provider: "local",
                localName: "Indic (Hinglish)",
                smartSelect: false,
                device: "Mac",
            }),
        ).toBe("Dictation and meetings: Indic (Hinglish), on this Mac");
    });

    test("names the computer on Linux", () => {
        expect(
            engineSummary({
                provider: "local",
                localName: "Parakeet TDT v3",
                smartSelect: false,
                device: "computer",
            }),
        ).toBe("Dictation and meetings: Parakeet TDT v3, on this computer");
    });

    test("says Smart Select picked the on-device model", () => {
        expect(
            engineSummary({
                provider: "groq",
                localName: "Parakeet TDT v3",
                smartSelect: true,
                device: "Mac",
            }),
        ).toBe(
            "Dictation: Groq (cloud) → backup: Parakeet TDT v3 (Smart Select) · " +
                "Meetings: Parakeet TDT v3 (Smart Select)",
        );
    });

    test("an on-device model not known yet is named generically, never left blank", () => {
        expect(
            engineSummary({ provider: "local", localName: null, smartSelect: true, device: "Mac" }),
        ).toBe("Dictation and meetings: the on-device model, on this Mac");
    });
});

describe("on-device model id", () => {
    const plan = { local: "parakeet-tdt-v3", recommended: "indic-hinglish", ready: true };

    test("a chosen model is the one that runs", () => {
        expect(onDeviceModelId("indic-hinglish", { ...plan, notice: null })).toBe("indic-hinglish");
    });

    test("Smart Select runs its plan's local model, not the recommended download", () => {
        expect(onDeviceModelId("smart-select", { ...plan, notice: null })).toBe("parakeet-tdt-v3");
    });

    test("Smart Select without a plan yet has no model", () => {
        expect(onDeviceModelId("smart-select", null)).toBeNull();
    });
});
