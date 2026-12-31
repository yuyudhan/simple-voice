// FilePath: apps/mobile/src-tauri/gen/android/app/src/test/java/dev/yuyudhan/simplevoice/mobile/keyboard/KeyboardStatusTest.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import org.junit.Assert.assertEquals
import org.junit.Test

class KeyboardStatusTest {
    private fun decide(
        ready: Boolean,
        needsKey: Boolean,
        microphone: Boolean,
        keyboardStyle: String = "full",
        haptics: Boolean = true,
    ) = KeyboardStatus.decide(
        line = "Groq Whisper · online",
        ready = ready,
        needsKey = needsKey,
        microphone = microphone,
        maxSeconds = 120,
        editMaxChars = 4000,
        keyboardStyle = keyboardStyle,
        haptics = haptics,
    )

    @Test
    fun aRevokedMicrophoneBlocksDictationEvenWhenTheCoreIsReady() {
        assertEquals(
            Status(KeyboardStatus.MICROPHONE_OFF, false, Fix.MICROPHONE, 120, 4000, compact = false, haptics = true),
            decide(ready = true, needsKey = false, microphone = false),
        )
    }

    @Test
    fun aMissingKeyIsReportedBeforeTheMicrophone() {
        assertEquals(
            Status(KeyboardStatus.GROQ_KEY_MISSING, false, Fix.GROQ_KEY, 120, 4000, compact = false, haptics = true),
            decide(ready = false, needsKey = true, microphone = false),
        )
    }

    @Test
    fun withKeyAndMicrophoneTheCoreLineStandsAndNothingOpensTheApp() {
        assertEquals(
            Status("Groq Whisper · online", true, null, 120, 4000, compact = false, haptics = true),
            decide(ready = true, needsKey = false, microphone = true),
        )
    }

    @Test
    fun theCompactStyleReachesTheKeyboardWhateverTheStatusSays() {
        assertEquals(true, decide(ready = true, needsKey = false, microphone = true, keyboardStyle = "compact").compact)
        assertEquals(true, decide(ready = false, needsKey = true, microphone = false, keyboardStyle = "compact").compact)
    }

    @Test
    fun anOlderCoreWithoutTheSettingShowsTheCompactBar() {
        assertEquals(true, decide(ready = true, needsKey = false, microphone = true, keyboardStyle = "").compact)
    }

    @Test
    fun onlyTheFullStyleOpensTheFullKeyboard() {
        assertEquals(false, decide(ready = true, needsKey = false, microphone = true, keyboardStyle = "full").compact)
    }

    @Test
    fun theHapticSwitchReachesTheKeyboardWhateverTheStatusSays() {
        assertEquals(false, decide(ready = true, needsKey = false, microphone = true, haptics = false).haptics)
        assertEquals(false, decide(ready = false, needsKey = true, microphone = false, haptics = false).haptics)
        assertEquals(true, decide(ready = true, needsKey = false, microphone = true).haptics)
    }
}
