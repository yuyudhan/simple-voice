// FilePath: src/features/settings/transcription/fallbackLanguage.test.ts
// The Fallback language setting is gone (T934): only Groq used it, to re-run a recording whose
// detected language was not one the user speaks, and Groq now picks that language itself
// (sv_domain::languages::rerun_language). Settings must not offer it or send it again.
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const SRC = join(import.meta.dir, "../../..");

describe("Fallback language", () => {
    test("the language picker offers no fallback language", () => {
        const picker = readFileSync(
            join(SRC, "features/settings/transcription/LanguagePicker.tsx"),
            "utf8",
        );
        expect(picker).not.toContain("Fallback language");
        expect(picker).not.toContain("fallbackLanguage");
    });

    test("settings and the language registry no longer carry it", () => {
        const types = readFileSync(join(SRC, "lib/api/types.ts"), "utf8");
        expect(types).not.toContain("fallbackLanguage");
        expect(types).not.toMatch(/^\s*fallback: boolean;/m);
    });
});
