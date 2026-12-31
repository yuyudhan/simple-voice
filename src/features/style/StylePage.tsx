// FilePath: src/features/style/StylePage.tsx
import { ArrowRight } from "lucide-react";
import type { ModelInfo, Settings } from "../../lib/api";
import { useSettings } from "../../app/SettingsContext";
import { useShell } from "../../app/ShellContext";
import { Badge, Button, Card, PageHeader } from "../../ui";
import { useModels } from "../settings/models/useModels";
import { FormattingPoints } from "./FormattingPoints";
import { GlobalStyle } from "./GlobalStyle";
import { StyleOverrides } from "./StyleOverrides";
import "./style.css";

const DESCRIPTION =
    "How dictated text is punctuated: one global style, with optional styles per kind of app " +
    "and per app.";

function providerSummary(
    settings: Settings,
    models: ModelInfo[] | null,
): { name: string; detail: string; warning?: string } {
    switch (settings.postProcessing) {
        case "apple": {
            const apple = models?.find((m) => m.id === "apple-intelligence");
            return {
                name: "Apple Intelligence",
                detail: "On this Mac",
                warning: apple?.status === "unsupported" ? "Not available" : undefined,
            };
        }
        case "local": {
            const local = models?.find((m) => m.id === settings.localLlmModel);
            return {
                name: local?.name ?? "Local model",
                detail: "On this Mac",
                warning:
                    models !== null && local?.status !== "ready" ? "Not downloaded" : undefined,
            };
        }
        case "groq":
            return {
                name: `Groq · ${settings.groqFormattingModel}`,
                detail: "At Groq with your API key; an on-device model takes over when it fails",
            };
        case "off":
            return {
                name: "Off",
                detail: "Only the built-in clean-up runs: your dictionary, snippets, capitals and spacing.",
            };
    }
}

export function StylePage() {
    const { settings } = useSettings();
    const { navigate } = useShell();
    const { models } = useModels();
    const provider = providerSummary(settings, models);

    return (
        <>
            <PageHeader title="Style" description={DESCRIPTION} />

            <h2 className="style-section-title caps-label">Global style</h2>
            <GlobalStyle />

            <StyleOverrides />

            <Card className="style-note">
                <FormattingPoints />
                <div className="style-provider">
                    <div className="style-provider__text">
                        <span className="caps-label">Formatting provider</span>
                        <span className="style-provider__name">
                            {provider.name}
                            {provider.warning && <Badge tone="warning">{provider.warning}</Badge>}
                        </span>
                        <span className="style-provider__detail">{provider.detail}</span>
                    </div>
                    <Button
                        variant="secondary"
                        size="sm"
                        onClick={() => {
                            navigate("formatting");
                        }}
                    >
                        Change in Settings
                        <ArrowRight className="style-provider__arrow" aria-hidden="true" />
                    </Button>
                </div>
            </Card>
        </>
    );
}
