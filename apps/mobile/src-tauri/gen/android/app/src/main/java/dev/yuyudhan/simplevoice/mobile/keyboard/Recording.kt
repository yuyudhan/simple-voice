// FilePath: apps/mobile/src-tauri/gen/android/app/src/main/java/dev/yuyudhan/simplevoice/mobile/keyboard/Recording.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

import java.io.File

/** A microphone capture in progress: [WavRecorder] on a phone. */
internal interface Take {
    /** The loudest sample of the last buffer, from 0 to 1, for the meter. */
    val level: Float

    /** Stops and keeps the audio; returns its length in milliseconds. */
    fun stop(): Long

    /** Stops and deletes the audio. */
    fun cancel()
}

/** A finished recording on its way to the core: the take to stop, its file, and its edit. */
internal class Recorded(val take: Take, val file: File, val edit: EditRequest?)

/**
 * The keyboard's one recording (MB-14). The mic starts it and its second tap hands it over to be
 * sent ([finish]); the cancel key throws it away ([cancel]), so nothing is sent and nothing typed.
 * [Recorded.edit] is the selection being edited, null while the mic dictates.
 */
internal class Recording {
    private var current: Recorded? = null

    val active: Boolean get() = current != null

    /** The live take, for the level meter. */
    val take: Take? get() = current?.take

    /** The recording is an instruction for the selected text, not a dictation. */
    val editing: Boolean get() = current?.edit != null

    fun start(take: Take, file: File, edit: EditRequest?) {
        current = Recorded(take, file, edit)
    }

    /** Hands the recording over to be sent; null when nothing is recording. */
    fun finish(): Recorded? = current.also { current = null }

    /** Stops the recording and deletes its audio; false when nothing was recording. */
    fun cancel(): Boolean {
        val dropped = current ?: return false
        current = null
        dropped.take.cancel()
        return true
    }
}
