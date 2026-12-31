// FilePath: apps/mobile/src/features/voice/useVoiceReady.ts
import { invoke } from "@tauri-apps/api/core";
import { useCallback, useEffect, useState } from "react";
import { useSettings } from "../../../../../src/app/SettingsContext";
import { events } from "../../../../../src/lib/api";
import { useTauriEvent } from "../../../../../src/lib/useTauriEvent";
import { useOnReturn } from "../../app/useOnReturn";

/** The keyboard's own status (crates/sv-mobile), of which setup needs one field. */
interface VoiceStatus {
    /** Dictating needs a step in the app first: a key, a choice or a download. */
    needsKey: boolean;
}

/** Whether the voice chosen now can transcribe, read again when the choice, the Groq key
 *  (`keySaved`) or a download changes, and on every return to the app; null until known. */
export function useVoiceReady(keySaved: boolean): boolean | null {
    const { settings } = useSettings();
    const [ready, setReady] = useState<boolean | null>(null);
    const [reads, setReads] = useState(0);
    const readAgain = useCallback(() => {
        setReads((count) => count + 1);
    }, []);
    useTauriEvent(events.modelsChanged, readAgain);
    useOnReturn(readAgain);
    useEffect(() => {
        let live = true;
        invoke<VoiceStatus>("voice_status")
            .then((status) => {
                if (live) setReady(!status.needsKey);
            })
            .catch(() => {
                if (live) setReady(false);
            });
        return () => {
            live = false;
        };
    }, [settings.phoneModel, settings.languages, keySaved, reads]);
    return ready;
}
