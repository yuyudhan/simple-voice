// FilePath: src/features/updates/UpdatedNotice.tsx
// The banner after an update worked: good news, so it wears the green success style. The
// banners that ask for something (a restart, a release to install) keep the accent tint.
// IconButton comes from its own module: the ui barrel also loads Modal, which needs a DOM at
// import time, and tests render this view.
import { CircleCheck, X } from "lucide-react";
import { IconButton } from "../../ui/Button";

export function UpdatedNotice({
    currentVersion,
    updatedFrom,
    onDismiss,
}: {
    currentVersion: string;
    updatedFrom: string;
    onDismiss: () => void;
}) {
    return (
        <div className="sv-update-banner sv-update-banner--success" role="status">
            <CircleCheck size={16} className="sv-update-banner__icon" aria-hidden="true" />
            <p className="sv-update-banner__text">
                <strong>Simple Voice is updated to {currentVersion}.</strong> You had {updatedFrom};
                your history, dictionary and settings are unchanged.
            </p>
            <IconButton label="Dismiss" icon={<X size={14} />} onClick={onDismiss} />
        </div>
    );
}
