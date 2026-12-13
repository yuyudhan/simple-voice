// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/KeyboardSizeTests.swift
// The keyboard size setting as the iPhone keyboard reads it from the app's status file (MB-12),
// mirroring the Android keyboard's KeyboardSizeTest.kt. Run with `swift test` on a Mac.

import Foundation
import XCTest

@testable import SvShared

final class KeyboardSizeTests: XCTestCase {
    func testTheFullStyleAlwaysShowsTheFullKeyboard() {
        XCTAssertEqual(KeyboardSize.of(style: .full, expanded: false), .full)
        XCTAssertEqual(KeyboardSize.of(style: .full, expanded: true), .full)
    }

    func testTheCompactStyleShowsTheBarUntilTheUserOpensTheFullKeyboard() {
        XCTAssertEqual(KeyboardSize.of(style: .compact, expanded: false), .compact)
        XCTAssertEqual(KeyboardSize.of(style: .compact, expanded: true), .expanded)
    }

    func testNoStatusYetKeepsTheFullKeyboard() {
        XCTAssertEqual(KeyboardSize.of(style: nil, expanded: false), .full)
    }

    func testTheStatusCarriesTheStyleRustWrites() throws {
        let json = #"{"line":"Groq Whisper · online","ready":true,"needsKey":false,"maxSeconds":300,"updatedAt":1,"keyboardStyle":"compact"}"#
        let status = try JSONDecoder().decode(SharedStatus.self, from: Data(json.utf8))
        XCTAssertEqual(status.keyboardStyle, .compact)
    }

    func testAStatusFromBeforeTheSettingKeepsTheFullKeyboard() throws {
        let json = #"{"line":"Groq Whisper · online","ready":true,"needsKey":false,"maxSeconds":300,"updatedAt":1}"#
        let status = try JSONDecoder().decode(SharedStatus.self, from: Data(json.utf8))
        XCTAssertNil(status.keyboardStyle)
        XCTAssertEqual(KeyboardSize.of(style: status.keyboardStyle, expanded: false), .full)
    }
}
