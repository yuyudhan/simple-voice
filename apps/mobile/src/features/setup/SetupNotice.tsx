// FilePath: apps/mobile/src/features/setup/SetupNotice.tsx
import { Button } from "../../../../../src/ui";
import { KeyboardCheckField } from "./KeyboardCheckField";
import type { SetupStep } from "./setupSteps";

interface SetupNoticeProps {
    steps: SetupStep[];
    busy: boolean;
    run: (action: () => Promise<unknown>) => void;
    onOpenVoice: () => void;
}

/** What keeps the keyboard from dictating, one thing at a time; nothing once all is done. */
export function SetupNotice({ steps, busy, run, onOpenVoice }: SetupNoticeProps) {
    const step = steps.find((candidate) => !candidate.done);
    if (!step) return null;
    const { icon: Icon, title, description, action, needsKeyboardOpen } = step;
    const done = steps.filter((candidate) => candidate.done).length;
    return (
        <section className="svm-notice" aria-label="Finish setting up">
            <p className="caps-label">
                Setup · {done} of {steps.length} done
            </p>
            <h2 className="svm-notice__title">
                <Icon aria-hidden="true" />
                {title}
            </h2>
            <p className="svm-notice__text">{description}</p>
            {needsKeyboardOpen && <KeyboardCheckField />}
            <Button
                variant="primary"
                loading={action !== null && busy}
                disabled={action?.disabled}
                onClick={() => {
                    if (action) run(action.run);
                    else onOpenVoice();
                }}
            >
                {action ? action.label : title}
            </Button>
        </section>
    );
}
