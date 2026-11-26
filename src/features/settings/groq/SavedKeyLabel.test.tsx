// FilePath: src/features/settings/groq/SavedKeyLabel.test.tsx
// A saved Groq key is named by its last four characters only, so the user can tell which key is
// in use without the card ever showing the key itself.
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { renderToStaticMarkup } from "react-dom/server";
import { SavedKeyLabel } from "./SavedKeyLabel";

const KEY = "example-groq-key-0123456789WXYZ";

/** The rendered label's visible text. */
function shown(last4: string | null): string {
    return renderToStaticMarkup(<SavedKeyLabel last4={last4} />).replace(/<[^>]*>/g, "");
}

describe("saved Groq key", () => {
    test("shows only the key's last four characters", () => {
        expect(shown("WXYZ")).toBe("Key saved ····WXYZ");
    });

    test("never shows more than four characters, even when handed the whole key", () => {
        expect(shown(KEY)).toBe("Key saved ····WXYZ");
    });

    test("says only that a key is saved when its ending is unknown", () => {
        expect(shown(null)).toBe("Key saved");
    });

    test("the Groq key card names a saved key with this label", () => {
        const card = readFileSync(join(import.meta.dir, "GroqKeyField.tsx"), "utf8");
        expect(card).toContain("<SavedKeyLabel last4={groq.last4} />");
    });
});
