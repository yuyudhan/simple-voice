// FilePath: apps/mobile/src/features/settings/topics.ts
import type { Topic } from "../../app/useNavigation";

/** The name of each settings page, the same on its row, its title and the way back to it. */
export const TOPIC_TITLE: Record<Topic, string> = {
    language: "Language",
    moreLanguages: "More languages",
    voice: "Voice model",
    recording: "Recording",
    text: "Text",
    appStyles: "Style by app",
    keyboard: "Keyboard",
    setup: "Keyboard setup",
    appearance: "Appearance",
    privacy: "Privacy and keys",
    about: "About and help",
};

export function count(amount: number, one: string, many: string): string {
    return `${String(amount)} ${amount === 1 ? one : many}`;
}
