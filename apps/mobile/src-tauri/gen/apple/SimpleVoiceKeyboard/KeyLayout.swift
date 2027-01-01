// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/KeyLayout.swift
// The keys and rows of each layer, the same layout as the Android keyboard's KeyLayout.kt: a phone
// QWERTY with `123` and `#+=` layers. The top letter row holds the digits on a long press, and
// comma and full stop sit beside the space bar so a sentence never needs a layer switch.

import UIKit

/// One key on the keyboard. `text` types its text; the others act.
enum Key: Equatable {
    /// Types `text`; a long press types `alt` instead, shown small in the key's corner.
    case text(String, alt: String?)
    case shift
    case backspace
    case space
    case returnKey
    case nextKeyboard
    case switchLayer(Layer, label: String)
    /// Stops the recording and throws it away: nothing is sent or typed (MB-14).
    case cancel
    /// Opens the letter keys from the voice bar, and folds them back into it (MB-16).
    case openKeyboard, foldKeyboard
    /// Goes to this mode of the full keyboard.
    case mode(TypingMode)
    /// Opens the page of keys without letters from Developer mode, and goes back to its letters.
    case openKeys, closeKeys
    case escape
    case tab
    /// Held for the next key, which it turns into a Ctrl shortcut.
    case control
    /// Ctrl with this letter, in one tap.
    case shortcut(String)
    case move(CursorMove)
    case forwardDelete
    /// Lets a held Ctrl go, which brings the keys page's symbols back.
    case releaseControl

    var isFunction: Bool {
        switch self {
        case .text, .space: return false
        default: return true
        }
    }

    /// Acts on touch down and again while held.
    var repeats: Bool {
        switch self {
        case .backspace, .forwardDelete: return true
        case .move(let move): return move.isArrow
        default: return false
        }
    }

    /// Leaves a held Ctrl waiting, so it also reaches a letter on another layer.
    var keepsControl: Bool {
        switch self {
        case .shift, .switchLayer, .control: return true
        default: return false
        }
    }

    /// Share of the row's width, in letter-key units.
    var weight: CGFloat {
        switch self {
        case .space: return 4
        case .returnKey: return 1.8
        case .shift, .backspace: return 1.5
        case .nextKeyboard: return 1.1
        case .switchLayer: return 1.4
        default: return 1
        }
    }
}

enum Layer {
    case letters, numbers, symbols
}

/// Off, the next letter only, or every letter until tapped again (a double tap).
enum ShiftState {
    case off, once, locked
}

extension UITextDocumentProxy {
    /// Whether the field asks for a capital at the cursor.
    var wantsCapital: Bool {
        let before = documentContextBeforeInput ?? ""
        switch autocapitalizationType ?? .sentences {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return before.last.map { $0.isWhitespace } ?? true
        case .sentences:
            guard let last = before.last else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            guard let end = before.last(where: { !$0.isWhitespace }) else { return true }
            return end == "." || end == "!" || end == "?"
        @unknown default:
            return false
        }
    }
}

/// What the return key does in this field, and the SF Symbol that says so.
enum ReturnAction {
    case newline, send, search, go, next, done

    init(_ type: UIReturnKeyType?) {
        switch type {
        case .send: self = .send
        case .search, .google, .yahoo: self = .search
        case .go, .route, .join: self = .go
        case .next, .continue: self = .next
        case .done: self = .done
        default: self = .newline
        }
    }

    var symbol: String {
        switch self {
        case .newline: return "return"
        case .send: return "paperplane"
        case .search: return "magnifyingglass"
        case .go, .next: return "arrow.right"
        case .done: return "checkmark"
        }
    }

    var label: String {
        switch self {
        case .newline: return "Return"
        case .send: return "Send"
        case .search: return "Search"
        case .go: return "Go"
        case .next: return "Next"
        case .done: return "Done"
        }
    }
}

enum KeyLayout {
    static func rows(_ layer: Layer) -> [[Key]] {
        switch layer {
        case .letters:
            let top = "qwertyuiop".enumerated().map { index, letter in
                Key.text(String(letter), alt: String((index + 1) % 10))
            }
            return [
                top,
                letters("asdfghjkl"),
                [.shift] + letters("zxcvbnm") + [.backspace],
                [
                    .switchLayer(.numbers, label: "123"),
                    .nextKeyboard,
                    .text(",", alt: "!"),
                    .space,
                    .text(".", alt: "?"),
                    .returnKey,
                ],
            ]
        case .numbers:
            return [
                letters("1234567890"),
                texts("-", "/", ":", ";", "(", ")", "$", "&", "@", "\""),
                [.switchLayer(.symbols, label: "#+=")] + texts(".", ",", "?", "!", "'") + [.backspace],
                bottom(.switchLayer(.letters, label: "ABC")),
            ]
        case .symbols:
            return [
                texts("[", "]", "{", "}", "#", "%", "^", "*", "+", "="),
                texts("_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"),
                [.switchLayer(.numbers, label: "123")] + texts(".", ",", "?", "!", "'") + [.backspace],
                bottom(.switchLayer(.letters, label: "ABC")),
            ]
        }
    }

    /// The Developer keys, split evenly where they take two rows. Return is on the letter rows.
    static let developer: [Key] =
        [.escape, .tab, .control] + arrows + ["C", "V", "X", "Z", "S", "Q", "D"].map(Key.shortcut) + [.openKeys]

    /// The keys page (MB-23), eight to a row: two rows that stay, then four that show symbols and the
    /// usual shortcuts, or every Ctrl shortcut while Ctrl is held.
    static let page: [Key] =
        [.escape, .tab, .control] + arrows + [.backspace]
        + [.move(.lineStart), .move(.lineEnd), .move(.pageUp), .move(.pageDown)]
        + [.forwardDelete, .space, .returnKey, .closeKeys]
    static let pageSymbols: [Key] =
        letters("/-_|~`$&*#\\{}[]()<>=;:'\"") + ["C", "V", "X", "Z", "S", "Q", "D", "A"].map(Key.shortcut)
    static let pageShortcuts: [Key] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_".map { Key.shortcut(String($0)) } + [.releaseControl]
    private static let arrows = [CursorMove.left, .up, .down, .right].map(Key.move)

    /// The keys after the top bar's mic, in `KeyboardSize.barItems` order: the compact bar's
    /// cancel and globe keys (MB-14), or the full keyboard's other mode (MB-16); the mic itself
    /// belongs to the top bar.
    static func barKeys(_ size: KeyboardSize) -> [Key] {
        size.barItems.compactMap { item in
            switch item {
            case .mic: return nil
            case .cancel: return .cancel
            case .nextKeyboard: return .nextKeyboard
            case .mode:
                guard case .full(let mode) = size else { return nil }
                return .mode(mode.other)
            }
        }
    }

    private static func bottom(_ layerKey: Key) -> [Key] {
        [layerKey, .nextKeyboard, .space, .returnKey]
    }

    private static func letters(_ characters: String) -> [Key] {
        characters.map { Key.text(String($0), alt: nil) }
    }

    private static func texts(_ values: String...) -> [Key] {
        values.map { Key.text($0, alt: nil) }
    }
}
