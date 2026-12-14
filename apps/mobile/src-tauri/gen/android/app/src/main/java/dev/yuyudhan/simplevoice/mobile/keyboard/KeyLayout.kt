// FilePath: apps/mobile/src-tauri/gen/android/app/src/main/java/dev/yuyudhan/simplevoice/mobile/keyboard/KeyLayout.kt
package dev.yuyudhan.simplevoice.mobile.keyboard

/** One key on the keyboard. [Text] types its text; the others act. */
internal sealed class Key {
    /** Types [text]; a long press types [alt] instead, shown small in the key's corner. */
    data class Text(val text: String, val alt: String? = null) : Key()
    data object Shift : Key()
    data object Backspace : Key()
    data object Space : Key()
    data object Return : Key()
    data object NextKeyboard : Key()
    data class SwitchLayer(val layer: Layer, val label: String) : Key()

    /** Stops the recording and throws it away: nothing is sent or typed (MB-14). */
    data object Cancel : Key()
}

internal enum class Layer { LETTERS, NUMBERS, SYMBOLS }

/** Off, the next letter only, or every letter until tapped again (a double tap). */
internal enum class ShiftState { OFF, ONCE, LOCKED }

/**
 * How much room the keyboard takes (MB-12, MB-14): the short compact bar (the status, the
 * keyboard switch, cancel and the mic) or, when the user picks it, the full keyboard.
 */
internal enum class KeyboardSize {
    FULL,
    COMPACT,
    ;

    companion object {
        /** [compact] is the user's setting, compact unless they chose the full keyboard. */
        fun of(compact: Boolean): KeyboardSize = if (compact) COMPACT else FULL
    }
}

/** One thing in the top bar after the status line: a key, or the mic. */
internal sealed interface BarItem {
    data class Button(val key: Key) : BarItem
    data object Mic : BarItem
}

/**
 * The rows of each layer, top to bottom: a phone QWERTY with `123` and `#+=` layers. The top
 * letter row holds the digits on a long press, and comma and full stop sit beside the space bar
 * so a sentence never needs a layer switch.
 */
internal object KeyLayout {
    fun rows(layer: Layer): List<List<Key>> = when (layer) {
        Layer.LETTERS -> listOf(
            "qwertyuiop".mapIndexed { index, letter ->
                Key.Text(letter.toString(), ((index + 1) % 10).toString())
            },
            text("asdfghjkl"),
            listOf(Key.Shift) + text("zxcvbnm") + Key.Backspace,
            listOf(
                Key.SwitchLayer(Layer.NUMBERS, "123"),
                Key.NextKeyboard,
                Key.Text(",", "!"),
                Key.Space,
                Key.Text(".", "?"),
                Key.Return,
            ),
        )
        Layer.NUMBERS -> listOf(
            text("1234567890"),
            texts("-", "/", ":", ";", "(", ")", "$", "&", "@", "\""),
            listOf(Key.SwitchLayer(Layer.SYMBOLS, "#+=")) +
                texts(".", ",", "?", "!", "'") + Key.Backspace,
            bottom(Key.SwitchLayer(Layer.LETTERS, "ABC")),
        )
        Layer.SYMBOLS -> listOf(
            texts("[", "]", "{", "}", "#", "%", "^", "*", "+", "="),
            texts("_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"),
            listOf(Key.SwitchLayer(Layer.NUMBERS, "123")) +
                texts(".", ",", "?", "!", "'") + Key.Backspace,
            bottom(Key.SwitchLayer(Layer.LETTERS, "ABC")),
        )
    }

    /** The rows under the top bar: none in the compact bar. */
    fun rows(size: KeyboardSize, layer: Layer): List<List<Key>> = when (size) {
        KeyboardSize.FULL -> rows(layer)
        KeyboardSize.COMPACT -> emptyList()
    }

    /**
     * The top bar after the status line, start to end. The compact bar is only the keyboard
     * switch Android needs, cancel and the mic; the full keyboard types with its rows.
     */
    fun bar(size: KeyboardSize): List<BarItem> = when (size) {
        KeyboardSize.FULL -> listOf(BarItem.Mic)
        KeyboardSize.COMPACT -> listOf(BarItem.Button(Key.NextKeyboard), BarItem.Button(Key.Cancel), BarItem.Mic)
    }

    private fun bottom(layerKey: Key): List<Key> =
        listOf(layerKey, Key.NextKeyboard, Key.Space, Key.Return)

    private fun text(letters: String): List<Key> = letters.map { Key.Text(it.toString()) }

    private fun texts(vararg values: String): List<Key> = values.map { Key.Text(it) }
}
