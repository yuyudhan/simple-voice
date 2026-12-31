// FilePath: apps/mobile/src-tauri/gen/android/app/src/test/java/dev/yuyudhan/simplevoice/mobile/keyboard/HapticTest.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import org.junit.Assert.assertEquals
import org.junit.Test

/** A key, a recording and a failure feel different on every Android version the app runs on. */
class HapticTest {
    @Test
    fun keysRecordingsAndFailuresFeelDifferent() {
        for (sdk in 24..36) {
            val felt = listOf(Haptic.KEY, Haptic.RECORDING_STARTED, Haptic.FAILURE).map { it.constant(sdk) }
            assertEquals("Android API $sdk", 3, felt.toSet().size)
            assertEquals(Haptic.RECORDING_STARTED.constant(sdk), Haptic.RECORDING_STOPPED.constant(sdk))
        }
    }
}
