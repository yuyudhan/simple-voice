// FilePath: src/features/updates/updateNotice.test.ts
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import type { UpdateStatus } from "../../lib/api";
import { noticeClass, updateNotice } from "./updateNotice";

const BASE: UpdateStatus = {
    currentVersion: "0.4.1",
    latest: null,
    updateAvailable: false,
    checking: false,
    checkedAt: null,
    error: null,
    installing: false,
    installError: null,
    installedVersion: null,
    updatedFrom: null,
};

describe("update banner", () => {
    test("a finished update shows the success banner", () => {
        const notice = updateNotice({ ...BASE, updatedFrom: "0.4.0" }, null);
        expect(notice).toBe("updated");
        expect(noticeClass("updated").split(" ")).toContain("sv-update-banner--success");
    });

    test("pending updates keep the plain accent banner", () => {
        const available = updateNotice(
            { ...BASE, updateAvailable: true, latest: { version: "0.5.0", url: "u" } },
            null,
        );
        const installed = updateNotice({ ...BASE, installedVersion: "0.5.0" }, null);
        expect(available).toBe("available");
        expect(installed).toBe("installed");
        expect(noticeClass("available")).toBe("sv-update-banner");
        expect(noticeClass("installed")).toBe("sv-update-banner");
    });

    test("a skipped release falls through to the updated notice", () => {
        const status = {
            ...BASE,
            updateAvailable: true,
            latest: { version: "0.5.0", url: "u" },
            updatedFrom: "0.4.0",
        };
        expect(updateNotice(status, "0.5.0")).toBe("updated");
    });
});
