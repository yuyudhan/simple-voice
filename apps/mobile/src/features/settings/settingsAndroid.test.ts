// FilePath: apps/mobile/src/features/settings/settingsAndroid.test.ts
/// <reference types="bun" />
import { afterAll, afterEach, beforeAll, describe, expect, test } from "bun:test";
import type { FakePhoneOptions } from "../../testing/fakePhone";
import { openApp, startDom, stopDom, type Screens } from "../../testing/screens";

const READY = { fullAccess: null, selected: true } as const;

let app: Screens | null = null;

async function start(options: FakePhoneOptions = {}): Promise<Screens> {
    app = await openApp({ ...options, setup: { ...READY, ...options.setup } });
    return app;
}

beforeAll(() => {
    startDom("android");
});
afterEach(async () => {
    await app?.close();
    app = null;
});
afterAll(stopDom);

describe("Settings on Android", () => {
    test("offers only what an Android phone has", async () => {
        const screens = await start();
        await screens.tap("Settings");
        expect(screens.find("Voice model")).toBeNull();
        expect(screens.find("Recording")).toBeNull();
        expect(screens.find("Keyboard, Compact") === null).toBe(false);
    });

    test("the keyboard size keeps its value and changes alone", async () => {
        const screens = await start({ settings: { keyboardStyle: "full" } });
        await screens.tap("Settings", "Keyboard");
        expect(screens.find("Full")?.getAttribute("aria-checked")).toBe("true");
        await screens.tap("Compact");
        expect(screens.phone.patches).toEqual([{ keyboardStyle: "compact" }]);
    });

    test("the phone's back button closes a page, not the app", async () => {
        const screens = await start();
        await screens.tap("Settings", "Text", "Style by app");
        await screens.systemBack();
        expect(screens.title()).toBe("Text");
        await screens.systemBack();
        expect(screens.title()).toBe("Settings");
    });

    test("the keyboard's request for a key opens the page with the key", async () => {
        const screens = await start({ keyboardRequest: "groqKey", needsVoice: true });
        expect(screens.title()).toBe("Privacy and keys");
        expect(screens.find("Groq API key")).not.toBeNull();
        await screens.tap("Back to Settings");
        expect(screens.title()).toBe("Settings");
    });

    test("the keyboard's request for the microphone asks once, on the setup page", async () => {
        const screens = await start({
            keyboardRequest: "microphone",
            setup: { microphone: "denied" },
        });
        expect(screens.title()).toBe("Keyboard setup");
        const asked = screens.phone.commands.filter((name) => name === "request_microphone");
        expect(asked).toHaveLength(1);
    });

    test("without a key, the notice opens the page with the key", async () => {
        const screens = await start({ needsVoice: true });
        await screens.tap("Settings", "Add your Groq key");
        expect(screens.title()).toBe("Privacy and keys");
    });
});
