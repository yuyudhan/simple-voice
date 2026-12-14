// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/KeyboardSizeTests.swift
// The keyboard size as the iPhone keyboard reads it from the app's status file (MB-12) and the
// short bar it draws by default (MB-14), mirroring the Android keyboard's KeyboardSizeTest.kt.
// Run with `swift test` on a Mac.

import Foundation
import XCTest

@testable import SvShared

final class KeyboardSizeTests: XCTestCase {
    func testOnlyTheFullStyleShowsTheFullKeyboard() {
        XCTAssertEqual(KeyboardSize.of(style: .full), .full)
        XCTAssertEqual(KeyboardSize.of(style: .compact), .compact)
    }

    func testNoStatusYetShowsTheCompactBar() {
        XCTAssertEqual(KeyboardSize.of(style: nil), .compact)
    }

    func testTheCompactBarHasNoKeyRows() {
        XCTAssertFalse(KeyboardSize.compact.showsKeyRows)
        XCTAssertTrue(KeyboardSize.full.showsKeyRows)
    }

    func testTheCompactBarHoldsOnlyTheMicCancelAndTheKeyboardSwitch() {
        XCTAssertEqual(KeyboardSize.compact.barItems, [.mic, .cancel, .nextKeyboard])
    }

    func testTheFullKeyboardKeepsTheMicAloneInTheBar() {
        XCTAssertEqual(KeyboardSize.full.barItems, [.mic])
    }

    func testTheStatusCarriesTheStyleRustWrites() throws {
        let json = #"{"line":"Groq Whisper · online","ready":true,"needsKey":false,"maxSeconds":300,"updatedAt":1,"keyboardStyle":"full"}"#
        let status = try JSONDecoder().decode(SharedStatus.self, from: Data(json.utf8))
        XCTAssertEqual(status.keyboardStyle, .full)
        XCTAssertEqual(KeyboardSize.of(style: status.keyboardStyle), .full)
    }

    func testAStatusFromBeforeTheSettingShowsTheCompactBar() throws {
        let json = #"{"line":"Groq Whisper · online","ready":true,"needsKey":false,"maxSeconds":300,"updatedAt":1}"#
        let status = try JSONDecoder().decode(SharedStatus.self, from: Data(json.utf8))
        XCTAssertNil(status.keyboardStyle)
        XCTAssertEqual(KeyboardSize.of(style: status.keyboardStyle), .compact)
    }
}
