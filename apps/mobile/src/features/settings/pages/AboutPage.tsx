// FilePath: apps/mobile/src/features/settings/pages/AboutPage.tsx
import { useEffect, useState } from "react";
import { getVersion } from "@tauri-apps/api/app";
import { openUrl } from "@tauri-apps/plugin-opener";
import { errorMessage } from "../../../../../../src/lib/api";
import { SettingRow, SettingsGroup, useToast } from "../../../../../../src/ui";
import { LinkRow } from "../LinkRow";

const ISSUES_URL = "https://github.com/yuyudhan/simple-voice/issues";

export function AboutPage({ onOpenGuide }: { onOpenGuide: () => void }) {
    const { toast } = useToast();
    const [version, setVersion] = useState<string | null>(null);
    useEffect(() => {
        let live = true;
        getVersion()
            .then((next) => {
                if (live) setVersion(next);
            })
            .catch((error: unknown) => {
                if (live) toast(errorMessage(error), "danger");
            });
        return () => {
            live = false;
        };
    }, [toast]);
    return (
        <>
            <SettingsGroup title="Help">
                <LinkRow title="Setup guide" onClick={onOpenGuide} />
                <LinkRow
                    title="Report a problem"
                    value="GitHub"
                    external
                    onClick={() => {
                        void openUrl(ISSUES_URL).catch((error: unknown) => {
                            toast(errorMessage(error), "danger");
                        });
                    }}
                />
            </SettingsGroup>
            <SettingsGroup title="About">
                <SettingRow title="Version">
                    <span className="svm-row__value">{version}</span>
                </SettingRow>
            </SettingsGroup>
        </>
    );
}
