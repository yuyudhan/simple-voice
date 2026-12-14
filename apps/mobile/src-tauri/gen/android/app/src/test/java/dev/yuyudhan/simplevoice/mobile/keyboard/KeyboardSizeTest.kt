// FilePath: apps/mobile/src-tauri/gen/android/app/src/test/java/dev/yuyudhan/simplevoice/mobile/keyboard/KeyboardSizeTest.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class KeyboardSizeTest {
    @Test
    fun theCompactBarHasNoKeyRowsInAnyLayer() {
        for (layer in Layer.entries) {
            assertTrue(KeyLayout.rows(KeyboardSize.COMPACT, layer).isEmpty())
        }
    }

    @Test
    fun theCompactBarHoldsOnlyTheKeyboardSwitchCancelAndTheMic() {
        assertEquals(
            listOf(BarItem.Button(Key.NextKeyboard), BarItem.Button(Key.Cancel), BarItem.Mic),
            KeyLayout.bar(KeyboardSize.COMPACT),
        )
    }

    @Test
    fun theFullKeyboardKeepsItsRowsWithTheMicAloneInTheBar() {
        for (layer in Layer.entries) {
            assertEquals(KeyLayout.rows(layer), KeyLayout.rows(KeyboardSize.FULL, layer))
        }
        assertEquals(listOf(BarItem.Mic), KeyLayout.bar(KeyboardSize.FULL))
    }

    @Test
    fun onlyTheFullSettingDrawsTheFullKeyboard() {
        assertEquals(KeyboardSize.FULL, KeyboardSize.of(compact = false))
        assertEquals(KeyboardSize.COMPACT, KeyboardSize.of(compact = true))
    }
}
