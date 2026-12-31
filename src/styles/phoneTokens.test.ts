// FilePath: src/styles/phoneTokens.test.ts
/// <reference types="bun" />
import { expect, test } from "bun:test";
import { phoneTokenFiles, repositoryFile } from "./phoneTokens";

const css = await repositoryFile("src/styles/tokens.css").text();

// Red after a token change? Run `bun src/styles/phoneTokens.ts`.
for (const [path, expected] of phoneTokenFiles(css)) {
    test(`${path.split("/").at(-2) ?? ""}/${path.split("/").at(-1) ?? ""} matches tokens.css`, async () => {
        expect(await repositoryFile(path).text()).toBe(expected);
    });
}

// Colours typed by hand would escape the comparison above.
const DRAWN_BY_HAND = /0x(?:[0-9A-Fa-f]{2})?[0-9A-Fa-f]{6}\b/;

const DRAWING_CODE = [
    "apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/*.swift",
    "apps/mobile/src-tauri/gen/apple/SimpleVoiceWidget/*.swift",
    "apps/mobile/src-tauri/gen/android/app/src/main/java/dev/yuyudhan/simplevoice/mobile/keyboard/*.kt",
];

for (const pattern of DRAWING_CODE) {
    test(`${pattern} names tokens instead of colours`, async () => {
        const root = Bun.fileURLToPath(new URL("../../", import.meta.url));
        const paths = [...new Bun.Glob(pattern).scanSync(root)];
        expect(paths).not.toEqual([]);
        const own = paths.filter((path) => !path.endsWith("/SignalTokens.kt"));
        const texts = await Promise.all(own.map((path) => repositoryFile(path).text()));
        expect(own.filter((_, index) => DRAWN_BY_HAND.test(texts[index] ?? ""))).toEqual([]);
    });
}
