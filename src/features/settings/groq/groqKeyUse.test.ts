// FilePath: src/features/settings/groq/groqKeyUse.test.ts
// The saved Groq key may only be looked up where Groq is in use: the Groq transcription setup
// (shown while Groq transcription is on or after the user opens it) and the Groq formatting
// panel (shown only while Groq formats). Opening Settings, switching voice models or picking
// any other formatting provider must not touch it (T934).
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join, relative } from "node:path";

const SRC = join(import.meta.dir, "../../..");

function sources(dir: string): string[] {
    return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
        const path = join(dir, entry.name);
        if (entry.isDirectory()) return sources(path);
        return /\.tsx?$/.test(entry.name) && !entry.name.includes(".test.") ? [path] : [];
    });
}

/** Source files (relative to src/) whose code contains `needle`. */
function callers(needle: string): string[] {
    return sources(SRC)
        .filter((path) => readFileSync(path, "utf8").includes(needle))
        .map((path) => relative(SRC, path))
        .sort();
}

/** The body of `function name` in `file`, up to the next top-level function. */
function functionBody(file: string, name: string): string {
    const text = readFileSync(join(SRC, file), "utf8");
    const start = text.indexOf(`function ${name}(`);
    expect(start).toBeGreaterThanOrEqual(0);
    const next = text.indexOf("\nfunction ", start + 1);
    const nextExport = text.indexOf("\nexport function ", start + 1);
    const ends = [next, nextExport].filter((i) => i > 0);
    return text.slice(start, ends.length > 0 ? Math.min(...ends) : undefined);
}

describe("Groq key lookups", () => {
    test("only the Groq key hook asks the backend whether a key is saved", () => {
        expect(callers("api.groqKeyStatus(")).toEqual(["features/settings/groq/useGroqKey.ts"]);
    });

    test("only Groq-only components use the hook", () => {
        expect(callers("= useGroqKey()")).toEqual([
            "features/settings/formatting/GroqFormatting.tsx",
            "features/settings/groq/GroqTranscriptionGroup.tsx",
        ]);
    });

    test("the transcription page looks the key up only in the opened Groq setup", () => {
        const file = "features/settings/groq/GroqTranscriptionGroup.tsx";
        expect(functionBody(file, "GroqTranscriptionGroup")).not.toContain("= useGroqKey()");
        expect(functionBody(file, "GroqTranscriptionSetup")).toContain("= useGroqKey()");
    });

    test("the formatting page mounts the Groq panel only while Groq formats", () => {
        const text = readFileSync(
            join(SRC, "features/settings/formatting/FormattingProviders.tsx"),
            "utf8",
        );
        expect(text).toMatch(/settings\.postProcessing === "groq" &&\s*\(?\s*<GroqFormatting/);
    });
});
