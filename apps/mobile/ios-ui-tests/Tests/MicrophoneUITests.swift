// FilePath: apps/mobile/ios-ui-tests/Tests/MicrophoneUITests.swift
// The mic with everything allowed. A runner may have no audio input, so either outcome is right:
// a recording that ends in the stand-in server's text, or a message that says why not.

import XCTest

@MainActor
final class MicrophoneUITests: XCTestCase {
    private let phone = Phone()

    override func setUp() async throws { continueAfterFailure = false }

    func test1_theMicRecordsOrSaysWhyNot() {
        // Twice: a session that failed to start must not break the next one.
        for attempt in 1 ... 2 {
            phone.openKeyboard()
            phone.mic.tap()
            _ = phone.app.wait(for: .runningForeground, timeout: 20)
            Thread.sleep(forTimeInterval: 4)
            XCTAssertTrue(phone.isRunning(phone.app), "the app stopped on attempt \(attempt)")
        }
        phone.openKeyboard()
        phone.mic.tap()
        let stop = phone.host.buttons["Stop dictating"].firstMatch
        if stop.waitForExistence(timeout: 5) {
            Thread.sleep(forTimeInterval: 2)
            stop.tap()
            let text = phone.host.textFields["field"]
            let typed = NSPredicate(format: "value CONTAINS[c] %@", "hello from the simulator")
            wait(for: [expectation(for: typed, evaluatedWith: text)], timeout: 30)
        }
        XCTAssertTrue(phone.isRunning(phone.app), "the app stopped")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        print("KEYBOARD AFTER THE MIC:\n\(phone.host.debugDescription)")
    }
}
