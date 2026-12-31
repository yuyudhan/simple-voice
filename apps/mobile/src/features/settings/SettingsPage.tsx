// FilePath: apps/mobile/src/features/settings/SettingsPage.tsx
import type { ReactNode } from "react";
import { ChevronLeft } from "lucide-react";
import { PageHeader } from "../../../../../src/ui";

interface SettingsPageProps {
    title: string;
    description?: string;
    /** The page the back arrow returns to. */
    parent: string;
    onBack: () => void;
    children: ReactNode;
}

/** One settings topic: the way back, the title, then its groups. */
export function SettingsPage({ title, description, parent, onBack, children }: SettingsPageProps) {
    return (
        <>
            <div className="svm-back">
                <button
                    type="button"
                    className="svm-back__button"
                    aria-label={`Back to ${parent}`}
                    onClick={onBack}
                >
                    <ChevronLeft aria-hidden="true" />
                    {parent}
                </button>
            </div>
            <PageHeader title={title} description={description} />
            <div className="svm-groups">{children}</div>
        </>
    );
}
