// FilePath: src/features/settings/groq/SavedKeyLabel.tsx
// Names a saved Groq key by its last four characters only, so the user can tell which key is in
// use without the card ever showing the key itself. The slice keeps that true even if a caller
// were handed more of the key.

export function SavedKeyLabel({ last4 }: { last4: string | null }) {
    return <span>{last4 === null ? "Key saved" : `Key saved ····${last4.slice(-4)}`}</span>;
}
