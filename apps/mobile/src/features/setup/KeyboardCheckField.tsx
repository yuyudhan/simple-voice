// FilePath: apps/mobile/src/features/setup/KeyboardCheckField.tsx
import { TextField } from "../../../../../src/ui";

/**
 * A field to open the Simple Voice keyboard in. iPhone reports Full Access only to the keyboard,
 * which passes it on when it opens; without this the step stays "To do" after it is turned on.
 */
export function KeyboardCheckField() {
    return (
        <TextField
            aria-label="Check Full Access"
            placeholder="Tap here, then switch to Simple Voice"
            autoComplete="off"
        />
    );
}
