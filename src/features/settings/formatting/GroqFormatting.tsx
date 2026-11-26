// FilePath: src/features/settings/formatting/GroqFormatting.tsx
// The Groq formatting panel: what leaves the Mac, the Groq model and the key. Mounted only
// while Groq is the formatting provider, so the saved key is never looked up otherwise.
import type { ReactNode } from "react";
import { CloudNotice, GroqKeyField } from "../groq/GroqKeyField";
import { useGroqKey } from "../groq/useGroqKey";

export function GroqFormatting({
    modelField,
    test,
}: {
    modelField: ReactNode;
    /** The test button, given whether a key is saved. */
    test: (ready: boolean) => ReactNode;
}) {
    const groq = useGroqKey();
    return (
        <>
            <CloudNotice>
                Text leaves this Mac. Each dictation's transcript, your dictionary words, text you
                edit by voice and the corrections learning reads are sent to Groq (api.groq.com)
                under your account. When Groq fails or is slow, the local model or Apple
                Intelligence formats instead, if one is ready. While Groq is on, text around the
                cursor is never read for context.
            </CloudNotice>
            {modelField}
            <GroqKeyField groq={groq} />
            {test(groq.saved === true)}
        </>
    );
}
