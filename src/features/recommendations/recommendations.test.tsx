// FilePath: src/features/recommendations/recommendations.test.tsx
/// <reference types="bun" />
import { describe, expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import type { ModelInfo, Recommendation } from "../../lib/api";
import { ModelName } from "../settings/models/ModelName";
import { withProgress } from "./progress";
import { RecommendationCard } from "./RecommendationCard";
import { RecommendationsContext } from "./RecommendationsContext";

const item: Recommendation = {
    id: "tinyasr-for-hindi",
    title: "Try TinyASR for Hindi",
    text: "A small model.",
    why: "Fewest mistakes.",
    button: "Download and use TinyASR (70 MB)",
    action: { type: "use_model", model: "tinyasr" },
    progress: null,
};

const model: ModelInfo = {
    id: "tinyasr",
    kind: "transcription",
    provider: "telegram",
    name: "TinyASR",
    subtitle: "",
    speed: 95,
    accuracy: 78,
    languages: "Hindi",
    sizeMb: 70,
    status: "not_downloaded",
    reason: null,
    progress: null,
    license: null,
    source: null,
    streaming: false,
};

function render(items: Recommendation[], failures: Partial<Record<string, string>> = {}): string {
    const done = () => Promise.resolve();
    return renderToStaticMarkup(
        <RecommendationsContext value={{ items, busy: null, failures, apply: done, dismiss: done }}>
            <RecommendationCard />
            <ModelName model={model} />
        </RecommendationsContext>,
    );
}

describe("RecommendationCard", () => {
    test("shows what, why and the three choices", () => {
        const html = render([item]);
        for (const text of [
            "Recommended for you",
            item.title,
            item.text,
            item.why,
            item.button,
            "Not now",
            "Don&#x27;t show again",
        ]) {
            expect(html).toContain(text);
        }
    });

    test("is absent with nothing to suggest", () => {
        expect(render([])).not.toContain("Recommended");
    });

    test("text from the file is never markup", () => {
        const html = render([{ ...item, text: '<img src="x" onerror="alert(1)">' }]);
        expect(html).not.toContain("<img");
    });

    test("a download shows its progress instead of the button, a failure brings it back", () => {
        const step = { id: "tinyasr", fraction: 0.4, status: "downloading" as const };
        const running = render(withProgress([item], step));
        expect(running).toContain("Downloading 40%");
        expect(running).not.toContain(item.button);
        const failed = withProgress(withProgress([item], step), { ...step, status: "failed" });
        const html = render(failed, { [item.id]: "No space left." });
        expect(html).toContain("No space left.");
        expect(html).toContain(item.button);
    });

    test("another model's download changes nothing", () => {
        const other = { id: "whisper", fraction: 0.4, status: "downloading" as const };
        expect(withProgress([item], other)).toEqual([item]);
    });
});

describe("model picker", () => {
    test("badges only the recommended model", () => {
        expect(render([item])).toContain(">Recommended</span>");
        const page = { ...item, action: { type: "open_page" as const, page: "style" as const } };
        expect(render([page])).not.toContain(">Recommended</span>");
    });
});
