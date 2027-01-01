// FilePath: apps/mobile/src/testing/fakePhone.ts
// A phone for tests: the app's commands answered from memory, so a test can use the real screens
// and then look at what was saved.
import type {
    Insights,
    LanguageInfo,
    ModelInfo,
    Settings,
    SettingsPatch,
} from "../../../../src/lib/api";
import type { KeyboardSetup, KeyboardStep } from "../features/setup/setupApi";

const SETTINGS: Settings = {
    holdShortcut: "Fn",
    toggleShortcut: "Alt+Space",
    editShortcut: "",
    escapeCancels: false,
    microphone: null,
    languages: ["en", "hi"],
    fallbackLanguage: "hi",
    transcriptionModel: "parakeet-tdt-v3",
    transcriptionProvider: "local",
    groqWhisperModel: "whisper-large-v3-turbo",
    style: "formal",
    categoryStyles: {},
    appStyles: [],
    sounds: true,
    soundTheme: "soft",
    soundVolume: 0.3,
    muteWhileRecording: true,
    launchAtLogin: false,
    showBarAlways: false,
    pastedTextSeconds: 2,
    postProcessing: "local",
    localLlmModel: "qwen",
    groqFormattingModel: "qwen",
    meetingAssistant: "local",
    foregroundContext: false,
    ideContext: false,
    contextExcludedApps: [],
    liveTranscript: true,
    meetingSystemAudio: false,
    translationLanguage: "en",
    showInDock: true,
    theme: "system",
    restoreClipboard: false,
    maxRecordingSeconds: 300,
    onboardingComplete: true,
    checkForUpdates: true,
    skippedUpdate: "",
    dictionarySort: "name_asc",
    learnFromEdits: false,
    phoneModel: "parakeet-tdt-v3",
    appleSpeechOffline: true,
    sessionMinutes: 15,
    keyboardStyle: "compact",
    fullKeyboard: true,
    keyboardHaptics: true,
    smartRetry: true,
    boosterAutoDownload: true,
    vocabularyPacks: [],
    databaseDir: "",
};

const LANGUAGES: LanguageInfo[] = [
    ["en", "English", null, true],
    ["hi", "Hindi", "Devanagari", true],
    ["hi-Latn", "Hinglish", "Roman script", true],
    ["bn", "Bengali", null, false],
    ["de", "German", null, false],
    ["es", "Spanish", null, false],
    ["fr", "French", null, false],
    ["mr", "Marathi", null, false],
    ["ta", "Tamil", null, false],
].map(([tag, name, script, primary]) => ({
    tag: String(tag),
    name: String(name),
    script: typeof script === "string" ? script : null,
    primary: primary === true,
    fallback: tag !== "hi-Latn",
    translatable: true,
}));

function model(id: string, name: string, more: Partial<ModelInfo>): ModelInfo {
    return {
        id,
        name,
        kind: "transcription",
        provider: "parakeet",
        subtitle: "Runs on this iPhone",
        speed: 100,
        accuracy: 92,
        languages: "25 European languages",
        sizeMb: null,
        status: "ready",
        reason: null,
        progress: null,
        license: null,
        source: null,
        streaming: false,
        ...more,
    };
}

const MODELS: ModelInfo[] = [
    model("groq-whisper", "Groq Whisper", {
        provider: "groq",
        subtitle: "Online, with your own key",
        languages: "99 languages, incl. Hindi and Hinglish",
    }),
    model("apple-speech", "Apple Speech", {
        provider: "apple",
        subtitle: "Built into iOS 26",
        languages: "On-device locales",
        streaming: true,
    }),
    model("tiny-asr", "TinyASR", {
        provider: "telegram",
        subtitle: "Smallest download. Hears one language per recording",
        languages: "English, Hindi and Marathi",
        status: "not_downloaded",
        sizeMb: 70,
        source: "https://huggingface.co",
    }),
    model("parakeet-tdt-v3", "Parakeet TDT v3", {
        sizeMb: 480,
        streaming: true,
        source: "https://huggingface.co",
    }),
];

const READY: KeyboardSetup = {
    enabled: true,
    fullAccess: true,
    selected: null,
    microphone: "granted",
};

const INSIGHTS: Insights = {
    totalWords: 0,
    totalDictations: 0,
    wordsPerMinute: 0,
    timeSavedMinutes: 0,
    dictionaryFixes: 0,
    wordsCorrected: 0,
    currentStreak: 0,
    longestStreak: 0,
    wordsThisMonth: 0,
    monthChangePercent: null,
    days: [],
    categories: [],
    topApps: [],
    hours: [],
    bests: {
        longestDictationWords: 0,
        bestDayWords: 0,
        bestDayDate: null,
        busiestDayDictations: 0,
        busiestDayDate: null,
    },
};

export interface FakePhoneOptions {
    settings?: Partial<Settings>;
    setup?: Partial<KeyboardSetup>;
    keySaved?: boolean;
    /** The voice chosen cannot transcribe yet. */
    needsVoice?: boolean;
    /** Android: the step the keyboard opened the app for. */
    keyboardRequest?: KeyboardStep;
    /** What a word list another app handed over holds. */
    openedFile?: { id: number; words: number; rules: number };
    /** Adding it fails. */
    importFails?: boolean;
}

export interface FakePhone {
    settings: Settings;
    /** Every settings change the screens asked for, in order. */
    patches: SettingsPatch[];
    /** Every other command, by name, in order. */
    commands: string[];
    /** Handles one Tauri command; give it to `mockIPC`. */
    answer: (command: string, args?: unknown) => unknown;
}

function isPatch(args: unknown): args is { patch: SettingsPatch } {
    return typeof args === "object" && args !== null && "patch" in args;
}

export function fakePhone(options: FakePhoneOptions = {}): FakePhone {
    let request = options.keyboardRequest ?? null;
    let opened = options.openedFile ?? null;
    const phone: FakePhone = {
        settings: { ...SETTINGS, ...options.settings },
        patches: [],
        commands: [],
        answer: (command, args) => {
            if (command === "update_settings" && isPatch(args)) {
                phone.patches.push(args.patch);
                phone.settings = { ...phone.settings, ...args.patch };
                return phone.settings;
            }
            phone.commands.push(command);
            switch (command) {
                case "get_settings":
                    return phone.settings;
                case "list_languages":
                    return LANGUAGES;
                case "list_models":
                    return MODELS;
                case "groq_key_status":
                    return { saved: options.keySaved === true };
                case "voice_status":
                    return { needsKey: options.needsVoice === true };
                case "get_keyboard_setup":
                    return { ...READY, ...options.setup };
                case "take_keyboard_request": {
                    const taken = request;
                    request = null;
                    return taken;
                }
                case "opened_vocabulary":
                    return opened;
                case "import_opened_vocabulary":
                    if (options.importFails) throw new Error("the database is locked");
                    opened = null;
                    return { added: 2, skipped: 1 };
                case "dismiss_opened_vocabulary":
                    opened = null;
                    return null;
                case "get_ready_session":
                    return {
                        until: null,
                        untilStopped: false,
                        openedByKeyboard: false,
                        problem: null,
                    };
                case "plugin:app|version":
                    return "0.0.7";
                case "get_insights":
                    return INSIGHTS;
                case "get_model_insights":
                    return { transcription: [], formatting: [] };
                case "list_history":
                case "list_dictionary":
                case "list_vocabulary_packs":
                case "list_known_apps":
                    return [];
                default:
                    return null;
            }
        },
    };
    return phone;
}
