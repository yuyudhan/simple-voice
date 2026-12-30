// FilePath: src/features/recommendations/publishedFile.test.ts
// The file every installed app reads must match its published schema. The Rust tests of
// `sv-recommend` check the same file against what the app accepts.
/// <reference types="bun" />
import { expect, test } from "bun:test";
import Ajv from "ajv";
import published from "../../../recommendations/v1.json";
import schema from "../../../recommendations/v1.schema.json";

const validate = new Ajv({ allErrors: true }).compile(schema);

function withEntry(changes: object): object {
    return {
        schemaVersion: 1,
        recommendations: [
            {
                id: "one",
                title: "Title",
                text: "Text",
                why: "Why",
                platforms: ["macos"],
                priority: 1,
                action: { type: "open_page", page: "dictionary" },
                ...changes,
            },
        ],
    };
}

test("recommendations/v1.json matches its schema", () => {
    validate(published);
    expect(validate.errors ?? []).toEqual([]);
});

test("the schema refuses what the app would skip", () => {
    expect(validate(withEntry({}))).toBe(true);
    for (const changes of [
        { id: "Not An Id" },
        { platforms: [] },
        { region: "in" },
        { action: { type: "run_script", script: "x" } },
        { action: { type: "use_model", model: "tinyasr", url: "https://github.com/x" } },
        { action: { type: "change_setting", setting: "transcriptionProvider", value: "groq" } },
        { action: { type: "open_link", url: "https://example.com/" } },
        { action: { type: "open_link", url: "https://github.com.example.com/" } },
    ]) {
        expect(validate(withEntry(changes))).toBe(false);
    }
});
