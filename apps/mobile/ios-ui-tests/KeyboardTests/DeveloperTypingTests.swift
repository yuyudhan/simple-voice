// FilePath: apps/mobile/ios-ui-tests/KeyboardTests/DeveloperTypingTests.swift
// What the cursor and deleting keys do to a text and to a terminal (MB-17, MB-23), also when the next
// key comes before iOS has reported the last one. Taps in the simulator are too slow for that.

import UIKit
import XCTest

/// A field as a keyboard sees it: one line at a time, and no move past its ends. A terminal keeps its
/// text and ignores the cursor.
@MainActor
private final class Field: NSObject, UITextDocumentProxy {
    private var characters: [Character]
    private var cursor: Int
    private let isTerminal: Bool
    private(set) var deletions = 0
    /// A variable, as UIKit declares it; a constant would not count as the field's answer.
    var autocorrectionType: UITextAutocorrectionType
    var documentIdentifier = UUID()

    init(_ text: String, autocorrection: UITextAutocorrectionType = .default, isTerminal: Bool = false) {
        let parts = text.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        characters = Array(parts.joined())
        cursor = parts[0].count
        autocorrectionType = autocorrection
        self.isTerminal = isTerminal
    }

    var shown: String { String(characters[..<cursor]) + "|" + String(characters[cursor...]) }

    var documentContextBeforeInput: String? {
        isSelected ? nil : String(characters[..<cursor].reversed().prefix { $0 != "\n" }.reversed())
    }
    var documentContextAfterInput: String? {
        isSelected ? nil : String(characters[cursor...].prefix { $0 != "\n" })
    }
    /// All of the text, until the cursor moves.
    var isSelected = false
    var selectedText: String? { isSelected ? String(characters) : nil }
    var documentInputMode: UITextInputMode? { nil }
    var hasText: Bool { !characters.isEmpty }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        guard !isTerminal, (0...characters.count).contains(cursor + offset) else { return }
        isSelected = false
        cursor += offset
    }
    func insertText(_ text: String) {
        if isSelected { (characters, cursor, isSelected) = ([], 0, false) }
        characters.insert(contentsOf: text, at: cursor)
        cursor += text.count
    }
    func deleteBackward() {
        deletions += 1
        guard cursor > 0 else { return }
        cursor -= 1
        characters.remove(at: cursor)
    }
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
}

@MainActor
private final class Host: DeveloperTypingHost {
    let field: Field
    var textDocumentProxy: any UITextDocumentProxy { field }
    let hasFullAccess = true
    let isFieldConnected = true
    private(set) var notices: [String] = []

    init(_ field: Field) { self.field = field }

    func showNotice(_ line: String) { notices.append(line) }
}

@MainActor
final class DeveloperTypingTests: XCTestCase {
    private func press(_ keys: [Key], in field: Field) -> Host {
        let host = Host(field)
        let typing = DeveloperTyping(host: host)
        for key in keys { handle(key, typing, field) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))
        return host
    }

    /// As KeyboardViewController does it.
    private func handle(_ key: Key, _ typing: DeveloperTyping, _ field: Field) {
        if typing.isWaiting(with: key, { self.handle(key, typing, field) }) { return }
        switch key {
        case .text(let text, _): field.insertText(text)
        case .move(let move): typing.move(move)
        case .forwardDelete: typing.deleteForward()
        case .shortcut(let letter): typing.control(letter)
        default: XCTFail("\(key)")
        }
    }

    private let slash = Key.text("/", alt: nil)

    func testAPageIsFiveLinesAndKeepsTheColumn() {
        let down = Field("ab|c\n1\n2\n3\n4\nvwxyz\n6")
        _ = press([.move(.pageDown)], in: down)
        XCTAssertEqual(down.shown, "abc\n1\n2\n3\n4\nvw|xyz\n6")
        let up = Field("0\nabc\n1\n2\n3\n4\nvw|xyz")
        _ = press([.move(.pageUp)], in: up)
        XCTAssertEqual(up.shown, "0\nab|c\n1\n2\n3\n4\nvwxyz")
    }

    func testAPageGoesOverEqualAndBlankLinesWithoutTypingAnything() {
        for autocorrection in [UITextAutocorrectionType.default, .no] {
            for lines in ["}\n}\n}\n}\n}\n}\n}", "x\n\n\n\n\n\n}"] {
                let field = Field("|" + lines, autocorrection: autocorrection)
                let host = press([.move(.pageDown)], in: field)
                let typed = field.shown.replacingOccurrences(of: "|", with: "")
                XCTAssertEqual(typed, lines)
                XCTAssertEqual(field.shown.prefix { $0 != "|" }.filter(\.isNewline).count, 5, field.shown)
                XCTAssertEqual(host.notices, [])
            }
        }
    }

    func testAPageEndsInTheLastLineAndTheFirst() {
        for autocorrection in [UITextAutocorrectionType.default, .no] {
            let down = Field("ab|c\ndef", autocorrection: autocorrection)
            _ = press([.move(.pageDown)], in: down)
            XCTAssertEqual(down.shown, "abc\nde|f")
            let up = Field("abc\nde|f", autocorrection: autocorrection)
            _ = press([.move(.pageUp)], in: up)
            XCTAssertEqual(up.shown, "ab|c\ndef")
        }
    }

    func testNoLineFurtherMovesNothingAndSaysSo() {
        for autocorrection in [UITextAutocorrectionType.default, .no] {
            for (move, notice) in [
                (CursorMove.down, "End of the text"), (.pageDown, "End of the text"), (.up, "Start of the text"),
            ] {
                let field = Field("a|bc", autocorrection: autocorrection)
                let host = press([.move(move)], in: field)
                XCTAssertEqual(field.shown, "a|bc", "\(move)")
                XCTAssertEqual(host.notices, [notice])
            }
        }
    }

    func testAKeyAfterAPageWaitsForIt() {
        let field = Field("|one\ntwo\nthree")
        _ = press([.move(.pageDown), slash, .text("-", alt: nil)], in: field)
        XCTAssertEqual(field.shown, "one\n/-|two\nthree")
    }

    func testDeleteTakesOnlyTheNextCharacter() {
        for autocorrection in [UITextAutocorrectionType.default, .no] {
            for (before, after) in [("a|bc", "a/|c"), ("ab|\ncd", "ab/|cd"), ("ab|", "ab/|")] {
                let field = Field(before, autocorrection: autocorrection)
                _ = press([.forwardDelete, slash], in: field)
                XCTAssertEqual(field.shown, after, "\(before) \(autocorrection.rawValue)")
            }
        }
    }

    func testDeleteDoesNotReachAnotherField() {
        let field = Field("ab|\ncd")
        let host = Host(field)
        let typing = DeveloperTyping(host: host)
        typing.deleteForward()
        field.documentIdentifier = UUID()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        XCTAssertEqual(field.deletions, 0)
        XCTAssertFalse(typing.isWaiting(with: slash, {}), "keys wait for ever")
    }

    func testATerminalThatShowsItsTextGetsTheKeysThemselves() {
        for (key, bytes) in [
            (Key.move(.pageUp), "\u{1B}[5~"), (.move(.lineStart), "\u{1B}[H"), (.move(.up), "\u{1B}[A"),
        ] {
            let field = Field("$ ls|", autocorrection: .no, isTerminal: true)
            _ = press([key], in: field)
            XCTAssertEqual(field.shown, "$ ls\(bytes)|")
        }
        let field = Field("$ l|s", autocorrection: .no, isTerminal: true)
        _ = press([.forwardDelete], in: field)
        XCTAssertEqual(field.shown, "$ l\u{1B}[3~|s")
        XCTAssertEqual(field.deletions, 0)
    }

    func testSelectedTextIsNotReplacedByAMove() {
        for move in [CursorMove.left, .lineStart, .pageDown] {
            let field = Field("a|bc", autocorrection: .no)
            field.isSelected = true
            _ = press([.move(move)], in: field)
            XCTAssertEqual(field.shown.filter { $0 != "|" }, "abc", "\(move)")
        }
    }

    func testQuickMovesThatCancelOutTypeNothing() {
        let field = Field("a|bc", autocorrection: .no)
        _ = press([.move(.lineEnd), .move(.lineStart), .forwardDelete, slash], in: field)
        XCTAssertEqual(field.shown, "/|bc")
    }

    func testAShortcutLeavesNothingInATextHoweverFastTheNextKey() {
        let field = Field("ab|")
        let host = press([.shortcut("A"), slash], in: field)
        XCTAssertEqual(field.shown, "ab/|")
        XCTAssertEqual(host.notices, ["Ctrl+A works only in terminal apps"])
    }
}
