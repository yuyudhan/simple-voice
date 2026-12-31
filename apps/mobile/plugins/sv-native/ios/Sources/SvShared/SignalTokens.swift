// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/SignalTokens.swift
// Written from src/styles/tokens.css by `bun src/styles/phoneTokens.ts`; do not edit by hand.

/// Signal's colours as 0xAARRGGBB, and its shape and motion.
struct SignalTokens {
    let bg: UInt32
    let surface: UInt32
    let surfaceHover: UInt32
    let panel: UInt32
    let border: UInt32
    let borderStrong: UInt32
    let text: UInt32
    let muted: UInt32
    let faint: UInt32
    let accent: UInt32
    let accentHover: UInt32
    let accentText: UInt32
    let accent3: UInt32
    let onAccent: UInt32
    let success: UInt32
    let warning: UInt32
    let danger: UInt32
    let backdrop: UInt32
    let shadowOverlay: UInt32
    let shadowOverlayEdge: UInt32

    /// Points.
    static let radiusControl = 6.0
    /// Seconds.
    static let duration = 0.15

    static let light = SignalTokens(
        bg: 0xFFFCFCFC,
        surface: 0xFFF4F4F5,
        surfaceHover: 0xFFEBEBED,
        panel: 0xFFFFFFFF,
        border: 0xFFE6E6E9,
        borderStrong: 0xFFD2D2D7,
        text: 0xFF151518,
        muted: 0xFF62626B,
        faint: 0xFF9D9DA6,
        accent: 0xFFF0521A,
        accentHover: 0xFFD9460F,
        accentText: 0xFFB93A0B,
        accent3: 0xFFFAB393,
        onAccent: 0xFFFFFFFF,
        success: 0xFF1C7F47,
        warning: 0xFF8F6200,
        danger: 0xFFC42639,
        backdrop: 0x47151518,
        shadowOverlay: 0x29151518,
        shadowOverlayEdge: 0x0F151518
    )

    static let dark = SignalTokens(
        bg: 0xFF111113,
        surface: 0xFF18181B,
        surfaceHover: 0xFF222226,
        panel: 0xFF1A1A1D,
        border: 0xFF29292E,
        borderStrong: 0xFF3A3A41,
        text: 0xFFEDEDF0,
        muted: 0xFFA2A2AB,
        faint: 0xFF66666F,
        accent: 0xFFFF6A2E,
        accentHover: 0xFFFF8352,
        accentText: 0xFFFF8A5C,
        accent3: 0xFF9C3A14,
        onAccent: 0xFF1A0B04,
        success: 0xFF5FD08F,
        warning: 0xFFF0C05A,
        danger: 0xFFFF6B7A,
        backdrop: 0x8C000000,
        shadowOverlay: 0x8C000000,
        shadowOverlayEdge: 0x0FFFFFFF
    )
}
