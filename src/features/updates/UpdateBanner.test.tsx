// FilePath: src/features/updates/UpdateBanner.test.tsx
// After an update the banner reports success, so it uses the green success tokens; the banners
// that ask for something (a restart, an available release) keep the accent tint.
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { renderToStaticMarkup } from "react-dom/server";
import { UpdatedNotice } from "./UpdatedNotice";

const css = readFileSync(join(import.meta.dir, "updates.css"), "utf8");

/** The declarations of the rule whose selector is exactly `selector`. */
function rule(selector: string): string {
    const start = css.indexOf(`${selector} {`);
    expect(start).toBeGreaterThanOrEqual(0);
    return css.slice(start, css.indexOf("}", start));
}

describe("UpdatedNotice", () => {
    const html = renderToStaticMarkup(
        <UpdatedNotice currentVersion="0.5.0" updatedFrom="0.4.1" onDismiss={() => undefined} />,
    );

    test("says which versions, with the success style", () => {
        expect(html).toContain("Simple Voice is updated to 0.5.0.");
        expect(html).toContain("You had 0.4.1");
        expect(html).toContain('class="sv-update-banner sv-update-banner--success"');
    });

    test("the success style is the app's green tokens, border, tint and icon", () => {
        const banner = rule(".sv-update-banner--success");
        expect(banner).toContain("var(--success)");
        expect(banner).toContain("var(--success-soft)");
        expect(rule(".sv-update-banner--success .sv-update-banner__icon")).toContain(
            "color: var(--success)",
        );
    });

    test("the plain banner keeps the accent tint", () => {
        expect(rule(".sv-update-banner")).toContain("var(--accent-tint)");
    });
});
