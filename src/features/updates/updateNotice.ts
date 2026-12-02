// FilePath: src/features/updates/updateNotice.ts
// Which update banner shows for a status, and how it looks: pure, so it is testable without the
// settings and toast contexts the banner itself reads.
import type { UpdateStatus } from "../../lib/api";

/** installed: a restart finishes it; available: a release to install; updated: it just worked. */
export type UpdateNotice = "installed" | "available" | "updated";

export function updateNotice(
    status: UpdateStatus,
    skippedUpdate: string | null,
): UpdateNotice | null {
    if (status.installedVersion !== null) return "installed";
    const latest = status.latest;
    if (status.updateAvailable && latest && latest.version !== skippedUpdate) return "available";
    if (status.updatedFrom !== null) return "updated";
    return null;
}

/** Pending updates use the accent tint; a finished update reads as success. */
export function noticeClass(notice: UpdateNotice): string {
    return notice === "updated" ? "sv-update-banner sv-update-banner--success" : "sv-update-banner";
}
