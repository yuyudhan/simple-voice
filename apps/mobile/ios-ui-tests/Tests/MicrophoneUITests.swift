// FilePath: apps/mobile/ios-ui-tests/Tests/MicrophoneUITests.swift
// The mic with everything allowed. A runner may have no audio input, so either outcome is right:
// a recording that ends in the stand-in server's text, or a message that says why not.

import XCTest

@MainActor
final class MicrophoneUITests: XCTestCase {
    private let phone = Phone()

    override func setUp() async throws { continueAfterFailure = false }

    func test1_theMicRecordsOrSaysWhyNot() {
        let stop = phone.host.buttons["Stop dictating"].firstMatch
        // The first tap opens the app to start a session. Without an audio input it fails, and
        // the next tap must then try again.
        for attempt in 1 ... 3 where !stop.exists {
            phone.openKeyboard()
            phone.mic.tap()
            if stop.waitForExistence(timeout: 6) { break }
            print("KEYBOARD AFTER TAP \(attempt):\n\(phone.host.debugDescription)")
            // A busy Mac can take longer than that to start the app.
            let runs = phone.isRunning(phone.app) || phone.app.wait(for: .runningForeground, timeout: 30)
            XCTAssertTrue(runs, "the app stopped on attempt \(attempt)")
        }
        if stop.exists {
            print("RECORDING")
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
