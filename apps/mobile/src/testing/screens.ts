// FilePath: apps/mobile/src/testing/screens.ts
// Opens the whole phone app in a DOM, as an iPhone or an Android phone, and uses it by the names
// a screen reader reads out. The app is imported only after the DOM exists: it reads the user
// agent once, when it loads.
import { GlobalRegistrator } from "@happy-dom/global-registrator";
import { mockIPC } from "@tauri-apps/api/mocks";
import { fakePhone, type FakePhone, type FakePhoneOptions } from "./fakePhone";

const USER_AGENT = {
    iPhone: "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15",
    android: "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36",
};

export function startDom(phone: keyof typeof USER_AGENT) {
    GlobalRegistrator.register({
        url: "http://localhost/",
        settings: { navigator: { userAgent: USER_AGENT[phone] } },
    });
    Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
}

export async function stopDom() {
    Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: false });
    await GlobalRegistrator.unregister();
    // Test files share loaded modules; the next one may be another phone.
    for (const path of Object.keys(require.cache)) {
        if (path.includes("/src/") && !path.includes("node_modules")) {
            Reflect.deleteProperty(require.cache, path);
        }
    }
}

export interface Screens {
    phone: FakePhone;
    /** The page's title, read from its heading. */
    title: () => string;
    /** The scrolling part of the app. */
    main: () => HTMLElement;
    /** The one control with this accessible name; null when it is not on the page. */
    find: (name: string) => HTMLElement | null;
    tap: (...names: string[]) => Promise<void>;
    choose: (name: string, value: string) => Promise<void>;
    type: (name: string, text: string) => Promise<void>;
    /** The phone's own back button (Android). */
    systemBack: () => Promise<void>;
    /** Leaves for another app and comes back. */
    comeBack: () => Promise<void>;
    text: () => string;
    close: () => Promise<void>;
}

function nameOf(element: Element): string {
    return (element.getAttribute("aria-label") ?? element.textContent).trim();
}

/** A row's name is followed by its value ("Language, English"), so the start is enough. */
function matches(element: Element, name: string): boolean {
    const own = nameOf(element);
    return own === name || own.startsWith(`${name}, `);
}

export async function openApp(options: FakePhoneOptions = {}): Promise<Screens> {
    const phone = fakePhone(options);
    mockIPC(phone.answer, { shouldMockEvents: true });
    const { act, createElement } = await import("react");
    const { createRoot } = await import("react-dom/client");
    const { PlatformContext } = await import("../../../../src/app/PlatformContext");
    const { SettingsProvider } = await import("../../../../src/app/SettingsContext");
    const { ToastProvider } = await import("../../../../src/ui");
    const { MobileApp } = await import("../app/MobileApp");

    /** Lets the commands' answers arrive and the history events fire. */
    const settle = () => act(() => new Promise<void>((done) => setTimeout(done, 20)));
    const host = document.createElement("div");
    document.body.append(host);
    const root = createRoot(host);
    const settings = createElement(SettingsProvider, null, createElement(MobileApp));
    const app = createElement(ToastProvider, null, settings);
    act(() => {
        root.render(createElement(PlatformContext.Provider, { value: "mobile" }, app));
    });
    await settle();
    await settle();

    const find = (name: string) =>
        [
            // Dialogs stand beside the app, not in it.
            ...document.body.querySelectorAll<HTMLElement>("button, select, input"),
        ].find((element) => matches(element, name)) ?? null;
    const need = (name: string) => {
        const element = find(name);
        if (!element) throw new Error(`no "${name}" on the page: ${host.textContent}`);
        return element;
    };
    const main = () => {
        const element = host.querySelector("main");
        if (!element) throw new Error("the app shows no page");
        return element;
    };
    const change = async (name: string, value: string) => {
        const element = need(name);
        // React listens to the native setter, not to the property it put on the element.
        const native = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(element), "value");
        act(() => {
            native?.set?.call(element, value);
            const kind = element.tagName === "SELECT" ? "change" : "input";
            element.dispatchEvent(new Event(kind, { bubbles: true }));
        });
        await settle();
    };
    return {
        phone,
        main,
        find,
        title: () => host.querySelector("h1")?.textContent ?? "",
        tap: async (...names) => {
            for (const name of names) {
                act(() => {
                    need(name).click();
                });
                await settle();
            }
        },
        choose: change,
        type: change,
        systemBack: async () => {
            act(() => {
                window.history.back();
            });
            await settle();
        },
        comeBack: async () => {
            act(() => {
                document.dispatchEvent(new Event("visibilitychange"));
            });
            await settle();
        },
        text: () => host.textContent,
        close: async () => {
            act(() => {
                root.unmount();
            });
            host.remove();
            await settle();
        },
    };
}
