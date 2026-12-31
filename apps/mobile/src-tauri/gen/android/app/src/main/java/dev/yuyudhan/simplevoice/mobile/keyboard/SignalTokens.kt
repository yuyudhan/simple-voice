// FilePath: apps/mobile/src-tauri/gen/android/app/src/main/java/dev/yuyudhan/simplevoice/mobile/keyboard/SignalTokens.kt
// Written from src/styles/tokens.css by `bun src/styles/phoneTokens.ts`; do not edit by hand.
package dev.yuyudhan.simplevoice.mobile.keyboard

/** Signal's colours as 0xAARRGGBB, and its shape and motion. */
internal class SignalTokens(
    val bg: Int,
    val surface: Int,
    val surfaceHover: Int,
    val panel: Int,
    val border: Int,
    val borderStrong: Int,
    val text: Int,
    val muted: Int,
    val faint: Int,
    val accent: Int,
    val accentHover: Int,
    val accentText: Int,
    val accent3: Int,
    val onAccent: Int,
    val success: Int,
    val warning: Int,
    val danger: Int,
    val backdrop: Int,
    val shadowOverlay: Int,
    val shadowOverlayEdge: Int,
) {
    companion object {
        const val RADIUS_CONTROL_DP = 6.0f
        const val DURATION_MS = 150L

        val LIGHT = SignalTokens(
            bg = 0xFFFCFCFC.toInt(),
            surface = 0xFFF4F4F5.toInt(),
            surfaceHover = 0xFFEBEBED.toInt(),
            panel = 0xFFFFFFFF.toInt(),
            border = 0xFFE6E6E9.toInt(),
            borderStrong = 0xFFD2D2D7.toInt(),
            text = 0xFF151518.toInt(),
            muted = 0xFF62626B.toInt(),
            faint = 0xFF9D9DA6.toInt(),
            accent = 0xFFF0521A.toInt(),
            accentHover = 0xFFD9460F.toInt(),
            accentText = 0xFFB93A0B.toInt(),
            accent3 = 0xFFFAB393.toInt(),
            onAccent = 0xFFFFFFFF.toInt(),
            success = 0xFF1C7F47.toInt(),
            warning = 0xFF8F6200.toInt(),
            danger = 0xFFC42639.toInt(),
            backdrop = 0x47151518,
            shadowOverlay = 0x29151518,
            shadowOverlayEdge = 0x0F151518,
        )

        val DARK = SignalTokens(
            bg = 0xFF111113.toInt(),
            surface = 0xFF18181B.toInt(),
            surfaceHover = 0xFF222226.toInt(),
            panel = 0xFF1A1A1D.toInt(),
            border = 0xFF29292E.toInt(),
            borderStrong = 0xFF3A3A41.toInt(),
            text = 0xFFEDEDF0.toInt(),
            muted = 0xFFA2A2AB.toInt(),
            faint = 0xFF66666F.toInt(),
            accent = 0xFFFF6A2E.toInt(),
            accentHover = 0xFFFF8352.toInt(),
            accentText = 0xFFFF8A5C.toInt(),
            accent3 = 0xFF9C3A14.toInt(),
            onAccent = 0xFF1A0B04.toInt(),
            success = 0xFF5FD08F.toInt(),
            warning = 0xFFF0C05A.toInt(),
            danger = 0xFFFF6B7A.toInt(),
            backdrop = 0x8C000000.toInt(),
            shadowOverlay = 0x8C000000.toInt(),
            shadowOverlayEdge = 0x0FFFFFFF,
        )
    }
}
