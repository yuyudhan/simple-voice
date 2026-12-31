// FilePath: apps/mobile/src-tauri/gen/android/app/src/main/java/dev/yuyudhan/simplevoice/mobile/keyboard/Palette.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import android.content.res.Configuration

/**
 * Which Signal token ([SignalTokens]) each part of the keyboard takes in each theme. The keyboard is
 * a well with keys lifted one step above it. Letter keys are
 * the brightest step (as on a phone keyboard, so the eye finds them first); function keys sit
 * between them and the well.
 */
internal data class Palette(
    /** Keyboard well: light `--surface-hover`, dark `--surface`. */
    val background: Int,
    /** Letter and space keys: light `--panel`, dark `--border-strong`. */
    val key: Int,
    /** A letter key held down: light `--border-strong`, dark `--faint`. */
    val keyPressed: Int,
    /** Shift, delete, layer, globe and plain return: light `--border-strong`, dark `--border`. */
    val functionKey: Int,
    /** A function key held down: light `--panel`, dark `--border-strong`. */
    val functionPressed: Int,
    /** The 1 dp edge under every key that lifts it off the well: `--backdrop`. */
    val keyEdge: Int,
    /** Hairlines between suggestions: `--border-strong`. */
    val divider: Int,
    val text: Int,
    val muted: Int,
    /** The long-press character in a key's corner: light `--faint`, dark `--muted`. */
    val hint: Int,
    val accent: Int,
    /** The accent held down: `--accent-hover`. */
    val accentPressed: Int,
    /** Accent-coloured text on the keys and popups: `--accent-text`. */
    val accentText: Int,
    /** The mic's recording halo, a step down the signal ramp: `--accent-3`. */
    val halo: Int,
    val onAccent: Int,
    /** The key preview floating above a key: the letter key's colour, as on the key itself. */
    val popup: Int,
    /** The popup's hairline and shadow: the two parts of `--shadow-overlay`. */
    val popupEdge: Int,
    val popupShadow: Int,
    val success: Int,
    val warning: Int,
    val danger: Int,
) {
    companion object {
        fun of(configuration: Configuration): Palette {
            val night = configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
            return if (night == Configuration.UI_MODE_NIGHT_YES) DARK else LIGHT
        }

        private val LIGHT = with(SignalTokens.LIGHT) {
            Palette(
                background = surfaceHover,
                key = panel,
                keyPressed = borderStrong,
                functionKey = borderStrong,
                functionPressed = panel,
                keyEdge = backdrop,
                divider = borderStrong,
                text = text,
                muted = muted,
                hint = faint,
                accent = accent,
                accentPressed = accentHover,
                accentText = accentText,
                halo = accent3,
                onAccent = onAccent,
                popup = panel,
                popupEdge = shadowOverlayEdge,
                popupShadow = shadowOverlay,
                success = success,
                warning = warning,
                danger = danger,
            )
        }

        private val DARK = with(SignalTokens.DARK) {
            Palette(
                background = surface,
                key = borderStrong,
                keyPressed = faint,
                functionKey = border,
                functionPressed = borderStrong,
                keyEdge = backdrop,
                divider = borderStrong,
                text = text,
                muted = muted,
                hint = muted,
                accent = accent,
                accentPressed = accentHover,
                accentText = accentText,
                halo = accent3,
                onAccent = onAccent,
                popup = borderStrong,
                popupEdge = shadowOverlayEdge,
                popupShadow = shadowOverlay,
                success = success,
                warning = warning,
                danger = danger,
            )
        }
    }
}
