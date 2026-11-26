// FilePath: src/features/settings/groq/useGroqKey.ts
// Whether a Groq API key is saved and its last four characters (the key itself stays behind the
// backend, in Simple Voice's own data folder).
// Every mounted copy of the hook hears a save or removal made through any other copy, so the
// key card and the provider notes on one page never disagree.
import { useCallback, useEffect, useState } from "react";
import { api, errorMessage, type GroqKeyStatus } from "../../../lib/api";

const CHANGED = "sv-groq-key-changed";

export interface GroqKeyState {
    /** `null` until the first answer. */
    saved: boolean | null;
    /** The saved key's last four characters, the only part the UI may show. */
    last4: string | null;
    /** Why the status could not be read. */
    error: string | null;
    /** Verifies the key with Groq, then saves it; rejects with Groq's reason. */
    save: (key: string) => Promise<void>;
    remove: () => Promise<void>;
}

function announce(status: GroqKeyStatus) {
    window.dispatchEvent(new CustomEvent<GroqKeyStatus>(CHANGED, { detail: status }));
}

function isKeyStatus(value: unknown): value is GroqKeyStatus {
    return typeof value === "object" && value !== null && "saved" in value && "last4" in value;
}

export function useGroqKey(): GroqKeyState {
    const [status, setStatus] = useState<GroqKeyStatus | null>(null);
    const [error, setError] = useState<string | null>(null);

    useEffect(() => {
        let current = true;
        api.groqKeyStatus().then(
            (status) => {
                if (current) setStatus(status);
            },
            (e: unknown) => {
                if (current) setError(errorMessage(e));
            },
        );
        const onChanged = (event: Event) => {
            if (event instanceof CustomEvent && isKeyStatus(event.detail)) {
                setStatus(event.detail);
                setError(null);
            }
        };
        window.addEventListener(CHANGED, onChanged);
        return () => {
            current = false;
            window.removeEventListener(CHANGED, onChanged);
        };
    }, []);

    const save = useCallback(async (key: string) => {
        const status = await api.saveGroqApiKey(key);
        announce(status);
    }, []);

    const remove = useCallback(async () => {
        const status = await api.removeGroqApiKey();
        announce(status);
    }, []);

    return {
        saved: status?.saved ?? null,
        last4: status?.last4 ?? null,
        error,
        save,
        remove,
    };
}
