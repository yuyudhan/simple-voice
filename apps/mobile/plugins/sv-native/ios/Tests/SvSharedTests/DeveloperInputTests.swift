// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/DeveloperInputTests.swift
// The characters and cursor moves behind the Developer keys (MB-17) and the keys page (MB-23).

import XCTest

@testable import SvShared

final class DeveloperInputTests: XCTestCase {
    func testCtrlMakesTheCharacterATerminalReads() {
        XCTAssertEqual(ControlCharacter.of("c"), "\u{03}")
        XCTAssertEqual(ControlCharacter.of("Q"), "\u{11}")
        XCTAssertEqual(ControlCharacter.of("z"), "\u{1A}")
        XCTAssertEqual(ControlCharacter.of("["), ControlCharacter.escape)
    }

    func testCtrlWithOtherKeysMakesNothing() {
        for key in ["1", " ", "€", "é", "`", "{", "", "ab"] { XCTAssertNil(ControlCharacter.of(key), key) }
    }

    /// Moves in a text with `|` as the cursor, seeing only the cursor's paragraph as an iPhone
    /// keyboard does, and returns it with the cursor where it landed.
    private func move(_ move: CursorMove, _ text: String) throws -> String {
        let parts = text.split(separator: "|", omittingEmptySubsequences: false)
        let characters = Array(parts.joined())
        var cursor = try XCTUnwrap(parts.first).count
        func paragraph() -> (before: String, after: String) {
            let before = characters[..<cursor].reversed().prefix { $0 != "\n" }.reversed()
            return (String(before), String(characters[cursor...].prefix { $0 != "\n" }))
        }
        let start = paragraph()
        cursor += move.crossing(before: start.before, after: start.after)
        cursor = min(max(cursor, 0), characters.count)
        let line = paragraph()
        cursor += move.landing(
            column: CursorMove.column(start.before), before: line.before, after: line.after
        )
        return String(characters[..<cursor]) + "|" + String(characters[cursor...])
    }

    func testLeftAndRightCrossLines() throws {
        XCTAssertEqual(try move(.left, "a\n|b"), "a|\nb")
        XCTAssertEqual(try move(.right, "a|\nb"), "a\n|b")
    }

    func testUpKeepsTheColumn() throws {
        XCTAssertEqual(try move(.up, "abcde\nwor|ld"), "abc|de\nworld")
        XCTAssertEqual(try move(.up, "hi\nwor|ld"), "hi|\nworld")
        XCTAssertEqual(try move(.up, "a\n\nwor|ld"), "a\n|\nworld")
        XCTAssertEqual(try move(.up, "one\ntwo\n|"), "one\n|two\n")
        XCTAssertEqual(try move(.up, "abc|de"), "|abcde")
    }

    func testDownKeepsTheColumn() throws {
        XCTAssertEqual(try move(.down, "abc|de\nworld"), "abcde\nwor|ld")
        XCTAssertEqual(try move(.down, "abc|de\nhi\nyou"), "abcde\nhi|\nyou")
        XCTAssertEqual(try move(.down, "abc|de\n\nyou"), "abcde\n|\nyou")
        XCTAssertEqual(try move(.down, "abc|de"), "abcde|")
    }

    func testHomeAndEndStayOnTheLine() throws {
        XCTAssertEqual(try move(.lineStart, "one\ntwo wo|rds\nend"), "one\n|two words\nend")
        XCTAssertEqual(try move(.lineEnd, "one\ntwo wo|rds\nend"), "one\ntwo words|\nend")
        XCTAssertEqual(CursorMove.lineStart.crossing(before: "", after: "abc"), 0)
        XCTAssertEqual(CursorMove.lineEnd.crossing(before: "abc", after: ""), 0)
    }
}
