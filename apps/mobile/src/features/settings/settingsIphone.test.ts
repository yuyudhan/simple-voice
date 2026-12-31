// FilePath: apps/mobile/src/features/settings/settingsIphone.test.ts
// Every setting the one long page used to hold is reachable from the first page, shows what was
// saved before, and changes only itself.
/// <reference types="bun" />
import { afterAll, afterEach, beforeAll, describe, expect, test } from "bun:test";
import type { SettingsPatch } from "../../../../../src/lib/api";
import type { FakePhoneOptions } from "../../testing/fakePhone";
import { openApp, startDom, stopDom, type Screens } from "../../testing/screens";

let app: Screens | null = null;

async function open(options: FakePhoneOptions = {}): Promise<Screens> {
    app = await openApp(options);
    await app.tap("Settings");
    return app;
}

function shown(screens: Screens, name: string): string | null {
    const control = screens.find(name);
    if (!control) throw new Error(`no "${name}" on ${screens.title()}: ${screens.text()}`);
    if (control instanceof HTMLSelectElement) return control.value;
    return control.getAttribute("aria-checked");
}

beforeAll(() => {
    startDom("iPhone");
});
afterEach(async () => {
    await app?.close();
    app = null;
});
afterAll(stopDom);

const NOTES = { bundleId: "com.example.notes", appName: "Notes", style: "formal" } as const;

/** Values an earlier version saved, none of them a default. */
const SAVED = {
    phoneModel: "groq-whisper",
    appleSpeechOffline: false,
    liveTranscript: false,
    sessionMinutes: 60,
    style: "casual",
    categoryStyles: { email: "formal" },
    appStyles: [NOTES],
    fullKeyboard: false,
    keyboardHaptics: false,
    theme: "dark",
    languages: ["en", "de"],
    fallbackLanguage: "de",
} satisfies SettingsPatch;

interface Setting {
    path: string[];
    control: string;
    /** What the control shows for the saved value. */
    shows: string;
    /** A new value for a select; a tap on the control, or on `tap`, without one. */
    pick?: string;
    tap?: string;
    patch: SettingsPatch;
}

const EMAIL = "Email style";

const SETTINGS: Setting[] = [
    {
        path: ["Voice model"],
        control: "Apple Speech when offline",
        shows: "false",
        patch: { appleSpeechOffline: true },
    },
    {
        path: ["Recording"],
        control: "Live transcript",
        shows: "false",
        patch: { liveTranscript: true },
    },
    {
        path: ["Recording"],
        control: "Stay ready for",
        shows: "60",
        pick: "5",
        patch: { sessionMinutes: 5 },
    },
    {
        path: ["Text", "Style by app"],
        control: EMAIL,
        shows: "formal",
        pick: "global",
        patch: { categoryStyles: {} },
    },
    {
        path: ["Text", "Style by app"],
        control: "Notes style",
        shows: "formal",
        pick: "casual",
        patch: { appStyles: [{ ...NOTES, style: "casual" }] },
    },
    {
        path: ["Keyboard"],
        control: "Full keyboard",
        shows: "false",
        patch: { fullKeyboard: true },
    },
    {
        path: ["Keyboard"],
        control: "Haptic feedback",
        shows: "false",
        patch: { keyboardHaptics: true },
    },
    {
        path: ["Appearance"],
        control: "Dark",
        shows: "true",
        tap: "System",
        patch: { theme: "system" },
    },
    {
        path: ["Language"],
        control: "Fallback language",
        shows: "de",
        pick: "en",
        patch: { fallbackLanguage: "en" },
    },
];

describe("every setting", () => {
    for (const { path, control, shows, pick, tap, patch } of SETTINGS) {
        test(`${[...path, control].join(" > ")} keeps its value and changes alone`, async () => {
            const screens = await open({ settings: SAVED });
            await screens.tap(...path);
            expect(shown(screens, control)).toBe(shows);
            expect(screens.phone.patches).toEqual([]);
            if (pick === undefined) await screens.tap(tap ?? control);
            else await screens.choose(control, pick);
            expect(screens.phone.patches).toEqual([patch]);
        });
    }

    test("the writing style is on Text", async () => {
        const screens = await open({ settings: SAVED });
        await screens.tap("Text");
        const casual = [...screens.main().querySelectorAll("[role=radio]")].filter(
            (card) => card.getAttribute("aria-checked") === "true",
        );
        expect(casual).toHaveLength(1);
        expect(casual[0]?.textContent).toContain("Casual");
    });

    test("the Groq key is under Privacy and keys whatever the voice, and saves", async () => {
        const screens = await open();
        await screens.tap("Privacy and keys");
        await screens.type("Groq API key", "a-key");
        await screens.tap("Save");
        expect(screens.phone.commands).toContain("save_groq_api_key");
    });

    test("looking through every page changes nothing", async () => {
        const screens = await open({ settings: SAVED });
        for (const topic of [
            "Language",
            "Voice model",
            "Recording",
            "Text",
            "Keyboard",
            "Appearance",
            "Privacy and keys",
            "About and help",
        ]) {
            await screens.tap(topic);
            expect(screens.title()).toBe(topic);
            await screens.tap("Back to Settings");
        }
        expect(screens.phone.patches).toEqual([]);
    });
});

describe("the first page", () => {
    test("shows what is set now and holds no control", async () => {
        const screens = await open({ settings: SAVED });
        const rows = [...screens.main().querySelectorAll("button")].map((row) =>
            row.getAttribute("aria-label"),
        );
        expect(rows).toEqual([
            "Language, English, German",
            "Voice model, Groq Whisper",
            "Recording, 1 hour",
            "Text, Casual",
            "Keyboard, Voice bar only",
            "Appearance, Dark",
            "Privacy and keys, No key",
            "About and help",
        ]);
        expect(screens.main().querySelectorAll("select, input, [role=switch]")).toHaveLength(0);
    });

    test("says once what blocks dictation, with one button", async () => {
        const screens = await open({ setup: { fullAccess: false, microphone: "denied" } });
        expect(screens.text()).toContain("Allow Full Access");
        expect(screens.text()).not.toContain("Allow the microphone");
        await screens.tap("Open settings");
        expect(screens.phone.commands).toContain("open_keyboard_settings");
    });

    test("without a usable voice, the button opens the voice models", async () => {
        const screens = await open({ needsVoice: true });
        await screens.tap("Choose a voice model");
        expect(screens.title()).toBe("Voice model");
    });

    test("a phone that is set up shows no notice", async () => {
        const screens = await open();
        expect(screens.main().querySelector("section[aria-label='Finish setting up']")).toBeNull();
    });
});

describe("languages", () => {
    test("a language from the long list is added and shows on the first page", async () => {
        const screens = await open();
        await screens.tap("Language", "More languages");
        await screens.type("Search languages", "tam");
        await screens.tap("Tamil");
        expect(screens.phone.patches).toEqual([
            { languages: ["en", "hi", "ta"], fallbackLanguage: "hi" },
        ]);
        await screens.tap("Back to Language", "Back to Settings");
        expect(screens.find("Language, 3 languages")).not.toBeNull();
    });

    test("removing the fallback language moves the fallback; the last one stays", async () => {
        const screens = await open();
        await screens.tap("Language", "HindiDevanagari");
        expect(screens.phone.patches).toEqual([{ languages: ["en"], fallbackLanguage: "en" }]);
        expect(screens.find("English")?.hasAttribute("disabled")).toBe(true);
    });
});

describe("the way back", () => {
    test("returns to the same scroll place and the row it came from", async () => {
        const screens = await open();
        screens.main().scrollTop = 180;
        await screens.tap("Text");
        expect(screens.main().scrollTop).toBe(0);
        screens.main().scrollTop = 90;
        await screens.tap("Style by app");
        expect(screens.main().scrollTop).toBe(0);
        await screens.tap("Back to Text");
        expect(screens.main().scrollTop).toBe(90);
        await screens.tap("Back to Settings");
        expect(screens.main().scrollTop).toBe(180);
        expect(document.activeElement?.getAttribute("data-topic")).toBe("text");
    });

    test("the Settings tab returns to the first page, another tab starts at its top", async () => {
        const screens = await open();
        screens.main().scrollTop = 180;
        await screens.tap("Text", "Style by app", "Settings");
        expect(screens.title()).toBe("Settings");
        await screens.tap("Text", "Dictionary");
        expect(screens.title()).toBe("Dictionary");
        expect(screens.main().scrollTop).toBe(0);
        await screens.tap("Settings", "Voice model", "Back to Settings");
        expect(screens.title()).toBe("Settings");
    });

    test("coming back from the phone's own settings stays on the page", async () => {
        const screens = await open();
        await screens.tap("Keyboard", "Keyboard setup");
        await screens.comeBack();
        await screens.tap("Back to Keyboard");
        expect(screens.title()).toBe("Keyboard");
    });
});
