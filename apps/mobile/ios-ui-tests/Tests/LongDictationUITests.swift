// FilePath: apps/mobile/ios-ui-tests/Tests/LongDictationUITests.swift
// A recording outlives its keyboard, a lock and even the app (MB-19). Needs what LockScreenUITests
// needs, and a voice that cannot answer, so every text fails: the setup tests' made-up
// Groq key, or `groq_stand_in.py --refuse` for a build that calls the stand-in.

import XCTest

@MainActor
final class LongDictationUITests: XCTestCase {
    private let phone = Phone()
    private var stop: XCUIElement { phone.host.buttons["Stop dictating"].firstMatch }
    private var notSent: XCUIElement { phone.host.buttons["Not sent · tap to retry"].firstMatch }

    override func setUp() async throws { continueAfterFailure = false }

    func test1_aRecordingGoesOnThroughOtherAppsAndALock() {
        startRecording()
        phone.settings.activate()
        Thread.sleep(forTimeInterval: 8)
        reopenKeyboard()
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the recording is gone:\n\(phone.host.debugDescription)")
        XCTAssertGreaterThanOrEqual(secondsShown(), 8, "the clock started again")
        phone.lock()
        Thread.sleep(forTimeInterval: 12)
        phone.unlock()
        reopenKeyboard()
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the lock ended it:\n\(phone.host.debugDescription)")
        XCTAssertGreaterThanOrEqual(secondsShown(), 20, "the clock started again")
        stop.tap()
        XCTAssertTrue(notSent.waitForExistence(timeout: 60), "no Retry:\n\(phone.host.debugDescription)")
    }

    func test2_aRecordingTheAppWasClosedOverIsFoundAtTheNextStart() {
        startRecording()
        Thread.sleep(forTimeInterval: 3)
        phone.app.terminate()
        phone.app.activate()
        XCTAssertTrue(phone.app.wait(for: .runningForeground, timeout: 30))
        phone.openTab("History")
        let closed = NSPredicate(format: "label CONTAINS 'closed before this was written down'")
        let row = phone.app.descendants(matching: .any).matching(closed).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "not in History:\n\(phone.app.debugDescription)")
        reopenKeyboard()
        XCTAssertTrue(notSent.waitForExistence(timeout: 20), "no Retry:\n\(phone.host.debugDescription)")
    }

    // MARK: Steps

    /// The first tap may open the app for a session.
    private func startRecording() {
        for _ in 1 ... 3 {
            phone.openKeyboard()
            phone.mic.tap()
            if stop.waitForExistence(timeout: 8) { return }
        }
        XCTFail("not recording:\n\(phone.host.debugDescription)")
    }

    private func reopenKeyboard() {
        phone.host.activate()
        let field = phone.host.textFields["field"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the host app did not open")
        field.tap()
        // iOS may show its own keyboard first; the globe at the bottom left brings ours.
        for _ in 0 ..< 5 {
            if stop.waitForExistence(timeout: 3) || phone.mic.exists { return }
            phone.host.coordinate(withNormalizedOffset: CGVector(dx: 0.095, dy: 0.963)).tap()
        }
        XCTFail("our keyboard did not open:\n\(phone.host.debugDescription)")
    }

    private func secondsShown() -> Int {
        let status = phone.host.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Recording'")).firstMatch
        let parts = status.label.components(separatedBy: " ").last?.split(separator: ":").compactMap { Int($0) } ?? []
        return parts.count == 2 ? parts[0] * 60 + parts[1] : -1
    }
}
