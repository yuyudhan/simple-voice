// FilePath: src/styles/phoneTokens.ts
/// <reference types="bun" />
// tokens.css for the phone code that cannot read CSS: the iPhone keyboard, recording card and
// launch screen, and the Android keyboard. `bun src/styles/phoneTokens.ts` writes the files after a
// token changed; phoneTokens.test.ts fails while they differ.
import { fileURLToPath } from "node:url";

const ROOT = new URL("../../", import.meta.url);
const SWIFT = "apps/mobile/plugins/sv-native/ios/Sources/SvShared/SignalTokens.swift";
const KOTLIN =
    "apps/mobile/src-tauri/gen/android/app/src/main/java/dev/yuyudhan/simplevoice/mobile/" +
    "keyboard/SignalTokens.kt";
const LAUNCH_COLOUR =
    "apps/mobile/src-tauri/gen/apple/Assets.xcassets/LaunchBackground.colorset/Contents.json";

/** The colour tokens the phones draw with. */
const COLOURS = [
    "bg",
    "surface",
    "surface-hover",
    "panel",
    "border",
    "border-strong",
    "text",
    "muted",
    "faint",
    "accent",
    "accent-hover",
    "accent-text",
    "accent-3",
    "on-accent",
    "success",
    "warning",
    "danger",
    "backdrop",
    "shadow-overlay",
    "shadow-overlay-edge",
] as const;

type Theme = Map<string, string>;

function block(css: string, selector: string): Theme {
    const start = css.indexOf(`${selector} {`);
    if (start < 0) throw new Error(`tokens.css has no ${selector} block`);
    const body = css.slice(start, css.indexOf("\n}", start)).replace(/\/\*[\s\S]*?\*\//g, "");
    const tokens: Theme = new Map();
    for (const [, name = "", value = ""] of body.matchAll(/--([\w-]+):\s*([^;]+);/g)) {
        tokens.set(name, value.trim());
    }
    // The overlay's shadow is a blur and a hairline; the phones draw the two apart.
    const [blur, edge] = tokens.get("shadow-overlay")?.match(/rgba\([^)]*\)/g) ?? [];
    if (blur && edge) tokens.set("shadow-overlay", blur).set("shadow-overlay-edge", edge);
    return tokens;
}

function token(theme: Theme, name: string): string {
    const value = theme.get(name);
    if (!value) throw new Error(`tokens.css has no --${name}`);
    return value;
}

/** `#rrggbb` or `rgba(r, g, b, a)` as AARRGGBB. */
function argb(value: string): string {
    const hex = /^#([0-9a-f]{6})$/i.exec(value)?.[1];
    if (hex) return `FF${hex.toUpperCase()}`;
    const parts = /^rgba\((\d+), (\d+), (\d+), ([\d.]+)\)$/.exec(value)?.slice(1).map(Number);
    if (parts?.length !== 4) throw new Error(`not a colour the phones can read: ${value}`);
    const [red = 0, green = 0, blue = 0, alpha = 0] = parts;
    return [Math.round(alpha * 255), red, green, blue]
        .map((channel) => channel.toString(16).padStart(2, "0"))
        .join("")
        .toUpperCase();
}

function number(theme: Theme, name: string, unit: string): number {
    const value = token(theme, name);
    if (!value.endsWith(unit)) throw new Error(`--${name} is not in ${unit}: ${value}`);
    return Number(value.slice(0, -unit.length));
}

function camel(name: string): string {
    return name.replace(/-(\w)/g, (_, letter: string) => letter.toUpperCase());
}

function swift(light: Theme, dark: Theme): string {
    const theme = (name: string, tokens: Theme) => [
        `    static let ${name} = SignalTokens(`,
        COLOURS.map((c) => `        ${camel(c)}: 0x${argb(token(tokens, c))}`).join(",\n"),
        "    )",
    ];
    return [
        `// FilePath: ${SWIFT}`,
        "// Written from src/styles/tokens.css by `bun src/styles/phoneTokens.ts`; do not edit by hand.",
        "",
        "/// Signal's colours as 0xAARRGGBB, and its shape and motion.",
        "struct SignalTokens {",
        ...COLOURS.map((c) => `    let ${camel(c)}: UInt32`),
        "",
        "    /// Points.",
        `    static let radiusControl = ${number(light, "radius-control", "px").toFixed(1)}`,
        "    /// Seconds.",
        `    static let duration = ${String(number(light, "dur", "ms") / 1000)}`,
        "",
        ...theme("light", light),
        "",
        ...theme("dark", dark),
        "}",
        "",
    ].join("\n");
}

function kotlin(light: Theme, dark: Theme): string {
    // Kotlin reads 0x80000000 and up as a Long.
    const int = (hex: string) => (hex < "80000000" ? `0x${hex}` : `0x${hex}.toInt()`);
    const theme = (name: string, tokens: Theme) => [
        `        val ${name} = SignalTokens(`,
        ...COLOURS.map((c) => `            ${camel(c)} = ${int(argb(token(tokens, c)))},`),
        "        )",
    ];
    return [
        `// FilePath: ${KOTLIN}`,
        "// Written from src/styles/tokens.css by `bun src/styles/phoneTokens.ts`; do not edit by hand.",
        "package dev.yuyudhan.simplevoice.mobile.keyboard",
        "",
        "/** Signal's colours as 0xAARRGGBB, and its shape and motion. */",
        "internal class SignalTokens(",
        ...COLOURS.map((c) => `    val ${camel(c)}: Int,`),
        ") {",
        "    companion object {",
        `        const val RADIUS_CONTROL_DP = ${number(light, "radius-control", "px").toFixed(1)}f`,
        `        const val DURATION_MS = ${String(number(light, "dur", "ms"))}L`,
        "",
        ...theme("LIGHT", light),
        "",
        ...theme("DARK", dark),
        "    }",
        "}",
        "",
    ].join("\n");
}

function launchColour(light: Theme, dark: Theme): string {
    const colour = (theme: Theme) => {
        const hex = argb(token(theme, "bg"));
        return {
            "color-space": "srgb",
            components: {
                alpha: "1.000",
                red: `0x${hex.slice(2, 4)}`,
                green: `0x${hex.slice(4, 6)}`,
                blue: `0x${hex.slice(6, 8)}`,
            },
        };
    };
    const contents = {
        colors: [
            { idiom: "universal", color: colour(light) },
            {
                idiom: "universal",
                appearances: [{ appearance: "luminosity", value: "dark" }],
                color: colour(dark),
            },
        ],
        info: { version: 1, author: "xcode" },
    };
    return `${JSON.stringify(contents, null, 2)}\n`;
}

/** Each generated file's path in the repository, and what it must hold. */
export function phoneTokenFiles(css: string): Map<string, string> {
    const light = block(css, ":root");
    // The dark block states only what differs.
    const dark: Theme = new Map([...light, ...block(css, ':root[data-theme="dark"]')]);
    return new Map([
        [SWIFT, swift(light, dark)],
        [KOTLIN, kotlin(light, dark)],
        [LAUNCH_COLOUR, launchColour(light, dark)],
    ]);
}

export function repositoryFile(path: string): Bun.BunFile {
    return Bun.file(fileURLToPath(new URL(path, ROOT)));
}

if (import.meta.main) {
    const css = await repositoryFile("src/styles/tokens.css").text();
    for (const [path, contents] of phoneTokenFiles(css)) {
        await Bun.write(repositoryFile(path), contents);
    }
}
