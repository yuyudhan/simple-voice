// FilePath: apps/mobile/src-tauri/gen/android/app/src/test/java/dev/yuyudhan/simplevoice/mobile/keyboard/RecordingTest.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class RecordingTest {
    private class FakeTake : Take {
        var stopped = false
        var cancelled = false
        override val level = 0f

        override fun stop(): Long {
            stopped = true
            return 1200
        }

        override fun cancel() {
            cancelled = true
        }
    }

    private val file = File("session.wav")

    @Test
    fun cancelThrowsTheRecordingAwaySoNothingIsSentOrTyped() {
        val recording = Recording()
        val take = FakeTake()
        recording.start(take, file, edit = null)

        assertTrue(recording.cancel())

        assertTrue(take.cancelled)
        assertFalse(take.stopped)
        assertFalse(recording.active)
        // The mic's next tap finds nothing to send, so no text can come back to insert.
        assertNull(recording.finish())
    }

    @Test
    fun cancelWithNothingRecordingDoesNothing() {
        assertFalse(Recording().cancel())
    }

    @Test
    fun theMicsSecondTapHandsTheRecordingOverOnce() {
        val recording = Recording()
        val take = FakeTake()
        recording.start(take, file, edit = null)

        val done = recording.finish()

        assertSame(take, done?.take)
        assertSame(file, done?.file)
        assertFalse(take.cancelled)
        assertFalse(recording.active)
        assertNull(recording.finish())
        // Too late to cancel: the recording is already on its way.
        assertFalse(recording.cancel())
    }

    @Test
    fun cancellingAnEditDropsTheEditWithIt() {
        val recording = Recording()
        recording.start(FakeTake(), file, EditRequest("hello", file))
        assertTrue(recording.editing)

        assertTrue(recording.cancel())

        assertFalse(recording.editing)
        assertNull(recording.finish())
    }
}
