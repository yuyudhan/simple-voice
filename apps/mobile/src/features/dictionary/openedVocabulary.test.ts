// FilePath: apps/mobile/src/features/dictionary/openedVocabulary.test.ts
// A word list sent to the phone is added only after a yes, then the Dictionary shows it.
/// <reference types="bun" />
import { afterAll, afterEach, beforeAll, expect, test } from "bun:test";
import { openApp, startDom, stopDom, type Screens } from "../../testing/screens";

let app: Screens | null = null;

beforeAll(() => {
    startDom("iPhone");
});
afterEach(async () => {
    await app?.close();
    app = null;
});
afterAll(stopDom);

test("a yes adds the words and shows the Dictionary", async () => {
    app = await openApp({ openedFile: { id: 1, words: 2, rules: 1 } });
    expect(document.body.textContent).toContain("2 words and 1 rule");
    expect(app.phone.commands).not.toContain("import_opened_vocabulary");
    await app.tap("Add");
    expect(app.phone.commands).toContain("import_opened_vocabulary");
    expect(app.title()).toBe("Dictionary");
    expect(document.body.textContent).toContain("Added 2, 1 already there");
});

test("Cancel drops the file", async () => {
    app = await openApp({ openedFile: { id: 1, words: 2, rules: 1 } });
    await app.tap("Cancel");
    expect(app.phone.commands).toContain("dismiss_opened_vocabulary");
    expect(app.phone.commands).not.toContain("import_opened_vocabulary");
    expect(app.find("Add")).toBeNull();
});

test("a file without words offers nothing to add", async () => {
    app = await openApp({ openedFile: { id: 1, words: 0, rules: 0 } });
    expect(document.body.textContent).toContain("no words");
    expect(app.find("Add")).toBeNull();
});

test("a file that could not be added can be tried again", async () => {
    app = await openApp({ openedFile: { id: 1, words: 2, rules: 1 }, importFails: true });
    await app.tap("Add");
    expect(document.body.textContent).toContain("the database is locked");
    expect(app.find("Add")).not.toBeNull();
});

test("the setup guide does not hide an opened file", async () => {
    app = await openApp({
        settings: { onboardingComplete: false },
        openedFile: { id: 1, words: 2, rules: 1 },
    });
    expect(document.body.textContent).toContain("2 words and 1 rule");
});
