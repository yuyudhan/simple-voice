// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/DeveloperInput.swift
// What the Developer keys put into a text field. An iPhone keyboard cannot press keys, only insert
// text and move the cursor, so Ctrl and Escape become the control characters a terminal reads and
// the arrows become cursor offsets.

import Foundation

public enum ControlCharacter {
    public static let escape = "\u{1B}"

    /// The character a terminal gets for Ctrl with `key`: Ctrl+C is 0x03. `nil` when there is none.
    public static func of(_ key: String) -> String? {
        guard key.count == 1, let ascii = key.uppercased().first?.asciiValue, (0x41...0x5F).contains(ascii)
        else { return nil }
        return String(UnicodeScalar(ascii & 0x1F))
    }
}

public enum ArrowDirection: Equatable {
    case left, right, up, down

    /// What a terminal reads for the arrow key.
    public var escapeSequence: String {
        switch self {
        case .up: return "\u{1B}[A"
        case .down: return "\u{1B}[B"
        case .right: return "\u{1B}[C"
        case .left: return "\u{1B}[D"
        }
    }

    /// The first move, in characters. Up and down leave the line; iOS shows a keyboard only the
    /// paragraph the cursor is in, so the column waits for `landing`, once the new line is known.
    /// Lines end at a line break: iOS does not say where a long one wraps.
    public func crossing(before: String, after: String) -> Int {
        switch self {
        case .left: return -1
        case .right: return 1
        case .up: return -(Self.column(before) + 1)
        case .down: return Self.rest(after) + 1
        }
    }

    /// The move from where `crossing` arrived, the line's end or start, to `column`.
    public func landing(column: Int, before: String, after: String) -> Int {
        switch self {
        case .left, .right: return 0
        case .up: return min(column - Self.column(before), 0)
        case .down: return min(column, Self.rest(after))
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
