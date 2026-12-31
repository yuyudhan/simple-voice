// FilePath: apps/mobile/src-tauri/gen/android/app/src/main/java/dev/yuyudhan/simplevoice/mobile/keyboard/KeyFeedback.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import android.content.Context
import android.media.AudioManager
import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View

/** What the user feels. */
internal enum class Haptic {
    KEY,

    /** A held key switching to its second meaning: firmer than a tap. */
    HOLD,

    /** One step of the space-bar cursor drag. */
    CURSOR,
    RECORDING_STARTED,
    RECORDING_STOPPED,
    FAILURE,
    ;

    /** Android's own feedback for it on version [sdk]; the confirm and reject patterns came in 11. */
    fun constant(sdk: Int): Int = when (this) {
        KEY -> HapticFeedbackConstants.KEYBOARD_TAP
        HOLD -> HapticFeedbackConstants.LONG_PRESS
        CURSOR -> HapticFeedbackConstants.CLOCK_TICK
        RECORDING_STARTED, RECORDING_STOPPED ->
            if (sdk >= Build.VERSION_CODES.R) {
                HapticFeedbackConstants.CONFIRM
            } else {
                HapticFeedbackConstants.CONTEXT_CLICK
            }
        FAILURE ->
            if (sdk >= Build.VERSION_CODES.R) {
                HapticFeedbackConstants.REJECT
            } else {
                HapticFeedbackConstants.LONG_PRESS
            }
    }
}

/**
 * The tick and click a key gives the moment a finger lands on it, not when it lifts, so typing
 * feels connected to the glass, and the taps of a recording (MB-20). Both follow the user's system
 * settings: the haptic constants obey "Touch feedback", and the one-argument
 * [AudioManager.playSoundEffect] plays only while "Touch sounds" is on (and, being a system sound,
 * stays quiet in silent and vibrate modes).
 */
internal class KeyFeedback(context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)

    /** The app's "Haptic feedback" switch. */
    var haptics = true

    fun press(view: View, key: Key?) {
        feel(view, Haptic.KEY)
        val sound = when (key) {
            Key.Space -> AudioManager.FX_KEYPRESS_SPACEBAR
            Key.Backspace -> AudioManager.FX_KEYPRESS_DELETE
            Key.Return -> AudioManager.FX_KEYPRESS_RETURN
            else -> AudioManager.FX_KEYPRESS_STANDARD
        }
        audio?.playSoundEffect(sound)
    }

    fun feel(view: View, haptic: Haptic) {
        if (haptics) view.performHapticFeedback(haptic.constant(Build.VERSION.SDK_INT))
    }
}
