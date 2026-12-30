// FilePath: src/features/recommendations/RecommendationsGroup.tsx
// Settings → App → Recommendations: the switch, and reading the published file now.
import { useState } from "react";
import { RefreshCw } from "lucide-react";
import { useSettings } from "../../app/SettingsContext";
import { api, errorMessage } from "../../lib/api";
import { Button, SettingRow, SettingsGroup, Toggle, useToast } from "../../ui";

const TITLE = "Show recommendations";

export function RecommendationsGroup() {
    const { settings, update } = useSettings();
    const { toast } = useToast();
    const [checking, setChecking] = useState(false);

    const check = async () => {
        setChecking(true);
        try {
            await api.checkRecommendations();
            toast("Recommendations are up to date.", "success");
        } catch (error) {
            toast(errorMessage(error), "danger");
        }
        setChecking(false);
    };

    return (
        <SettingsGroup title="Recommendations">
            <SettingRow
                title={TITLE}
                description="Suggests a model or a setting that may suit you better. Nothing changes until you press its button. Once a day, Simple Voice reads a public file from GitHub and picks what fits on this computer; nothing about you or this computer is sent."
            >
                <Button
                    size="sm"
                    icon={<RefreshCw size={13} />}
                    loading={checking}
                    disabled={!settings.showRecommendations}
                    onClick={() => {
                        void check();
                    }}
                >
                    Check now
                </Button>
                <Toggle
                    label={TITLE}
                    checked={settings.showRecommendations}
                    onChange={(showRecommendations) => {
                        void update({ showRecommendations });
                    }}
                />
            </SettingRow>
        </SettingsGroup>
    );
}
