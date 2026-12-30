// FilePath: apps/mobile/ios-ui-tests/Tests/ReadyUITests.swift
// How often the mic opens the app: once, then not again until the user turns the session off or the
// app is gone. Needs what LockScreenUITests needs.

import XCTest

@MainActor
final class ReadyUITests: XCTestCase {
    private let phone = Phone()

    private var turnOff: XCUIElement { phone.app.buttons["Turn off"].firstMatch }
    private var stop: XCUIElement { phone.host.buttons["Stop dictating"].firstMatch }

    override func setUp() async throws {
        continueAfterFailure = false
        phone.app.activate()
        phone.openTab("History")
        if turnOff.waitForExistence(timeout: 8) { turnOff.tap() }
        XCTAssertTrue(turnOff.waitForNonExistence(timeout: 10), "still ready after Turn off")
    }

    func test1_oneHopThenTheMicWorksInPlaceAlsoAfterALock() {
        hop()
        keepScreen("way-back")
        dictateInPlace()
        phone.lock()
        // iOS closes a locked phone's files after about 10 seconds.
        Thread.sleep(forTimeInterval: 15)
        phone.unlock()
        dictateInPlace()
    }

    func test2_anAppThatIsGoneOpensByTheSameTap() {
        hop()
        phone.app.terminate()
        hop()
        dictateInPlace()
    }

    func test3_turningOffLetsGoOfTheMicrophone() {
        hop()
        turnOff.tap()
        XCTAssertTrue(turnOff.waitForNonExistence(timeout: 10), "still ready after Turn off")
        hop()
    }

    // MARK: Steps

    /// A mic tap opens the app, which says how to go back.
    private func hop() {
        phone.openKeyboard()
        phone.mic.tap()
        XCTAssertTrue(phone.app.wait(for: .runningForeground, timeout: 20), "the app did not open")
        let back = phone.app.staticTexts["Ready. Go back and tap the mic."].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 30), "no way back:\n\(phone.app.debugDescription)")
    }

    private func dictateInPlace() {
        phone.openKeyboard()
        phone.mic.tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "not recording:\n\(phone.host.debugDescription)")
        XCTAssertNotEqual(phone.app.state, .runningForeground, "the app opened")
        stop.tap()
        Thread.sleep(forTimeInterval: 4)
    }

    private func keepScreen(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
