// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/KeyboardSizeTests.swift
// The view the iPhone keyboard opens in: the short voice bar by default (MB-14), the view the user
// left it in (MB-16), and never the letter keys once the app's switch is off (MB-12).

import Foundation
import XCTest

@testable import SvShared

final class KeyboardSizeTests: XCTestCase {
    private let suite = "KeyboardSizeTests"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testANewKeyboardIsTheVoiceBar() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let choice = KeyboardChoice(from: defaults)
        XCTAssertEqual(KeyboardSize.of(fullKeyboard: nil, choice: choice), .compact)
        XCTAssertEqual(KeyboardSize.of(fullKeyboard: true, choice: choice), .compact)
    }

    func testTheLastViewAndModeAreRemembered() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        KeyboardChoice(isOpen: true, mode: .developer).save(to: defaults)
        let choice = KeyboardChoice(from: defaults)
        XCTAssertEqual(KeyboardSize.of(fullKeyboard: true, choice: choice), .full(.developer))
        KeyboardChoice(isOpen: false, mode: .keys).save(to: defaults)
        XCTAssertEqual(KeyboardChoice(from: defaults), KeyboardChoice(isOpen: false, mode: .keys))
    }

    func testTheSwitchOffKeepsTheVoiceBar() {
        let open = KeyboardChoice(isOpen: true, mode: .english)
        XCTAssertEqual(KeyboardSize.of(fullKeyboard: false, choice: open), .compact)
    }

    func testTheMicIsInEveryView() {
        for size in [KeyboardSize.compact, .full(.english), .full(.developer), .full(.keys)] {
            XCTAssertEqual(size.barItems.first, .mic)
        }
    }

    func testTheStatusCarriesTheSwitchRustWrites() throws {
        let json = #"{"line":"Groq Whisper","ready":true,"needsKey":false,"maxSeconds":300,"updatedAt":1"#
        let off = try JSONDecoder().decode(SharedStatus.self, from: Data((json + #","fullKeyboard":false}"#).utf8))
        XCTAssertEqual(off.fullKeyboard, false)
        let older = try JSONDecoder().decode(SharedStatus.self, from: Data((json + "}").utf8))
        XCTAssertNil(older.fullKeyboard)
    }
}
