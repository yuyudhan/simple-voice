// FilePath: apps/mobile/src/features/setup/KeyboardChecklist.tsx
import { Badge, Button, SettingRow, SettingsGroup } from "../../../../../src/ui";
import { KeyboardCheckField } from "./KeyboardCheckField";
import type { SetupStep } from "./setupSteps";

interface KeyboardChecklistProps {
    steps: SetupStep[];
    busy: boolean;
    run: (action: () => Promise<unknown>) => void;
    onOpenVoice: () => void;
    onOpenGuide: () => void;
}

/**
 * Setting up the keyboard without leaving the app: each step shows whether the phone reports it
 * done, with a button that opens the right settings page. The last row opens the first-launch
 * guide again.
 */
export function KeyboardChecklist({
    steps,
    busy,
    run,
    onOpenVoice,
    onOpenGuide,
}: KeyboardChecklistProps) {
    const next = steps.find((step) => !step.done);
    return (
        <SettingsGroup>
            {steps.map(
                ({ id, icon: Icon, title, description, done, action, needsKeyboardOpen }) => (
                    <SettingRow
                        key={id}
                        title={
                            <span className="svm-setup__title">
                                <Icon aria-hidden="true" /> {title}
                            </span>
                        }
                        description={
                            needsKeyboardOpen ? (
                                <>
                                    {description}
                                    <KeyboardCheckField />
                                </>
                            ) : (
                                description
                            )
                        }
                    >
                        {done ? (
                            <Badge tone="success">Done</Badge>
                        ) : (
                            <Button
                                variant={id === next?.id ? "primary" : "secondary"}
                                size="sm"
                                loading={action !== null && busy}
                                disabled={action?.disabled}
                                onClick={() => {
                                    if (action) run(action.run);
                                    else onOpenVoice();
                                }}
                            >
                                {action ? action.label : "Set up"}
                            </Button>
                        )}
                    </SettingRow>
                ),
            )}
            <SettingRow
                title="Setup guide"
                description="The same steps one at a time, as on first launch."
            >
                <Button size="sm" onClick={onOpenGuide}>
                    Open guide
                </Button>
            </SettingRow>
        </SettingsGroup>
    );
}
