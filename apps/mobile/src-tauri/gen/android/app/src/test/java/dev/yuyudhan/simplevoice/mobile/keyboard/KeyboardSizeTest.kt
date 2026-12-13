// FilePath: apps/mobile/src-tauri/gen/android/app/src/test/java/dev/yuyudhan/simplevoice/mobile/keyboard/KeyboardSizeTest.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import org.junit.Assert.assertEquals
import org.junit.Test

class KeyboardSizeTest {
    @Test
    fun theCompactBarHoldsNextKeyboardDeleteReturnAndTheWayToTheFullKeyboard() {
        assertEquals(
            listOf(Key.NextKeyboard, Key.Backspace, Key.Return, Key.Expand),
            KeyLayout.compactBar(),
        )
    }

    @Test
    fun theFullStyleAlwaysDrawsTheFullKeyboard() {
        assertEquals(KeyboardSize.FULL, KeyboardSize.of(compact = false, expanded = false))
        assertEquals(KeyboardSize.FULL, KeyboardSize.of(compact = false, expanded = true))
    }

    @Test
    fun theCompactStyleDrawsTheBarUntilTheUserOpensTheFullKeyboard() {
        assertEquals(KeyboardSize.COMPACT, KeyboardSize.of(compact = true, expanded = false))
        assertEquals(KeyboardSize.EXPANDED, KeyboardSize.of(compact = true, expanded = true))
    }
}
