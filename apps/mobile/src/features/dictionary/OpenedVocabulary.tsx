// FilePath: apps/mobile/src/features/dictionary/OpenedVocabulary.tsx
// A word list another app handed over (AirDrop, Files): says what it holds and adds it on a yes.
import { useCallback, useState } from "react";
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { errorMessage, type ImportSummary } from "../../../../../src/lib/api";
import { formatNumber, pluralize } from "../../../../../src/lib/format";
import { useTauriEvent } from "../../../../../src/lib/useTauriEvent";
import { Button, Modal, useToast } from "../../../../../src/ui";

interface VocabularyFile {
    id: number;
    words: number;
    rules: number;
}

const opened = () => invoke<VocabularyFile | null>("opened_vocabulary");

/** Runs `callback` for each opened file, and once at the start for one that came before. */
async function vocabularyOpened(callback: () => void) {
    const unlisten = await listen<null>("vocabulary-opened", () => {
        callback();
    });
    callback();
    return unlisten;
}

function amount(count: number, noun: string): string {
    return `${formatNumber(count)} ${pluralize(count, noun)}`;
}

/** `onImported` runs once the words are in, e.g. to show the Dictionary. */
export function OpenedVocabulary({ onImported }: { onImported: () => void }) {
    const { toast } = useToast();
    const [found, setFound] = useState<VocabularyFile | null>(null);
    const [adding, setAdding] = useState(false);

    const look = useCallback(async () => {
        try {
            setFound(await opened());
        } catch (error) {
            // A file that could not be read is told once; a good one may wait behind it.
            toast(errorMessage(error), "danger");
            setFound(await opened().catch(() => null));
        }
    }, [toast]);
    useTauriEvent(vocabularyOpened, () => void look());

    /** The next file may have come meanwhile; it asks for itself. */
    async function answer<T>(command: string, file: VocabularyFile): Promise<T> {
        const result = await invoke<T>(command, { id: file.id });
        await look();
        return result;
    }

    async function add(file: VocabularyFile) {
        setAdding(true);
        try {
            const { added, skipped } = await answer<ImportSummary>(
                "import_opened_vocabulary",
                file,
            );
            const known = skipped > 0 ? `, ${formatNumber(skipped)} already there` : "";
            toast(`Added ${formatNumber(added)}${known}`, "success");
            onImported();
        } catch (error) {
            toast(errorMessage(error), "danger");
        } finally {
            setAdding(false);
        }
    }

    if (!found) return null;
    const dismiss = () => {
        if (!adding) void answer("dismiss_opened_vocabulary", found);
    };
    const isEmpty = found.words + found.rules === 0;
    return (
        <Modal
            open
            onClose={dismiss}
            title="Add to your dictionary?"
            width={420}
            footer={
                <>
                    <Button variant="ghost" disabled={adding} onClick={dismiss}>
                        {isEmpty ? "Close" : "Cancel"}
                    </Button>
                    {!isEmpty && (
                        <Button variant="primary" loading={adding} onClick={() => void add(found)}>
                            Add
                        </Button>
                    )}
                </>
            }
        >
            <p>
                {isEmpty
                    ? "This file has no words in it."
                    : `This file has ${amount(found.words, "word")} and ${amount(found.rules, "rule")}. ` +
                      "Entries you already have stay as they are."}
            </p>
        </Modal>
    );
}
