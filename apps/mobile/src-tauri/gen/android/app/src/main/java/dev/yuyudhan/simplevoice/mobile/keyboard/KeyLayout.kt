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

    /** Opens the full keyboard from the compact bar, until the keyboard is next opened. */
    data object Expand : Key()

    /** Goes back to the compact bar from a full keyboard it opened. */
    data object Collapse : Key()
}

internal enum class Layer { LETTERS, NUMBERS, SYMBOLS }

/** Off, the next letter only, or every letter until tapped again (a double tap). */
internal enum class ShiftState { OFF, ONCE, LOCKED }

/**
 * How much room the keyboard takes (MB-12): the full keyboard, the compact bar (the top bar with
 * [KeyLayout.compactBar] beside the mic), or the full keyboard opened from that bar, which keeps a
 * key back to it.
 */
internal enum class KeyboardSize {
    FULL,
    COMPACT,
    EXPANDED,
    ;

    companion object {
        /** [compact] is the user's setting; [expanded] whether they opened the full keyboard. */
        fun of(compact: Boolean, expanded: Boolean): KeyboardSize = when {
            !compact -> FULL
            expanded -> EXPANDED
            else -> COMPACT
        }
    }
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

    /** The compact bar's keys, beside the status and before the mic. */
    fun compactBar(): List<Key> = listOf(Key.NextKeyboard, Key.Backspace, Key.Return, Key.Expand)

    private fun bottom(layerKey: Key): List<Key> =
        listOf(layerKey, Key.NextKeyboard, Key.Space, Key.Return)

    private fun text(letters: String): List<Key> = letters.map { Key.Text(it.toString()) }

    private fun texts(vararg values: String): List<Key> = values.map { Key.Text(it) }
}
