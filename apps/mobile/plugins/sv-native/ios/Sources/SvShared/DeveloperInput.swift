// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/DeveloperInput.swift
// What the Developer keys put into a text field. An iPhone keyboard cannot press keys, only insert
// text and move the cursor, so Ctrl and Escape become the control characters a terminal reads and
// the arrows become cursor offsets.

import Foundation

public enum ControlCharacter {
    public static let escape = "\u{1B}"
    /// What a terminal reads for the key that deletes forwards.
    public static let forwardDelete = "\u{1B}[3~"

    /// The character a terminal gets for Ctrl with `key`: Ctrl+C is 0x03. `nil` when there is none.
    public static func of(_ key: String) -> String? {
        guard key.count == 1, let ascii = key.uppercased().first?.asciiValue, (0x41...0x5F).contains(ascii)
        else { return nil }
        return String(UnicodeScalar(ascii & 0x1F))
    }
}

/// A key that moves the cursor: the arrows, Home, End and the page keys.
public enum CursorMove: Equatable {
    case left, right, up, down, lineStart, lineEnd, pageUp, pageDown

    /// What a terminal reads for the key.
    public var escapeSequence: String {
        switch self {
        case .up: return "\u{1B}[A"
        case .down: return "\u{1B}[B"
        case .right: return "\u{1B}[C"
        case .left: return "\u{1B}[D"
        case .lineStart: return "\u{1B}[H"
        case .lineEnd: return "\u{1B}[F"
        case .pageUp: return "\u{1B}[5~"
        case .pageDown: return "\u{1B}[6~"
        }
    }

    public var isArrow: Bool { [.left, .right, .up, .down].contains(self) }
    public var isBackwards: Bool { [.left, .up, .lineStart, .pageUp].contains(self) }

    /// How many lines the key leaves. A page is short: iOS shows a keyboard one line at a time.
    public var lines: Int {
        switch self {
        case .up, .down: return 1
        case .pageUp, .pageDown: return 5
        case .left, .right, .lineStart, .lineEnd: return 0
        }
    }

    /// The first move, in characters. Up and down leave the line; iOS shows a keyboard only the
    /// paragraph the cursor is in, so the column waits for `landing`, once the new line is known.
    /// Lines end at a line break: iOS does not say where a long one wraps.
    public func crossing(before: String, after: String) -> Int {
        switch self {
        case .left: return -1
        case .right: return 1
        case .up, .pageUp: return -(Self.column(before) + 1)
        case .down, .pageDown: return Self.rest(after) + 1
        case .lineStart: return -Self.column(before)
        case .lineEnd: return Self.rest(after)
        }
    }

    /// The move from where `crossing` arrived, the line's end or start, to `column`.
    public func landing(column: Int, before: String, after: String) -> Int {
        switch self {
        case .left, .right, .lineStart, .lineEnd: return 0
        case .up, .pageUp: return min(column - Self.column(before), 0)
        case .down, .pageDown: return min(column, Self.rest(after))
        }
    }

    /// Characters between the last line break and the end of `text`.
    public static func column(_ text: String) -> Int {
        text.reversed().prefix { !$0.isNewline }.count
    }

    /// Characters up to the first line break of `text`.
    private static func rest(_ text: String) -> Int {
        text.prefix { !$0.isNewline }.count
    }
}
