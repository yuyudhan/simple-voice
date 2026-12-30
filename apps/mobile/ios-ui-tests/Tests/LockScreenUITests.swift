// FilePath: apps/mobile/ios-ui-tests/Tests/LockScreenUITests.swift
// The Lock Screen shows Simple Voice only while it records. Needs a session that can record: the
// setup tests ran, and the microphone is allowed.

import XCTest

@MainActor
final class LockScreenUITests: XCTestCase {
    private let phone = Phone()

    private var stopOnCard: XCUIElement { phone.springboard.buttons["Stop recording"].firstMatch }

    override func setUp() async throws { continueAfterFailure = false }

    override func tearDown() async throws {
        unlock()
        XCUIDevice.shared.appearance = .light
    }

    func test1_aReadySessionShowsNothing() {
        openSession()
        lock()
        keepScreen("ready")
        XCTAssertFalse(
            cardShows(), "a card without a recording:\n\(phone.springboard.debugDescription)")
    }

    func test2_aRecordingShowsACardUntilItIsStopped() {
        openSession()
        for (name, look) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            XCUIDevice.shared.appearance = look
            startRecording()
            lock()
            XCTAssertTrue(
                stopOnCard.waitForExistence(timeout: 10),
                "no card:\n\(phone.springboard.debugDescription)")
            keepScreen("recording-\(name)")
            stopOnCard.tap()
            XCTAssertTrue(
                stopOnCard.waitForNonExistence(timeout: 10), "the card stayed after the recording")
            XCTAssertFalse(cardShows(), "the card stayed after the recording")
            keepScreen("stopped-\(name)")
            unlock()
        }
    }

    func test3_aCancelledRecordingTakesItsCardAlong() {
        openSession()
        startRecording()
        phone.host.buttons["Cancel recording"].firstMatch.tap()
        lock()
        XCTAssertFalse(cardShows(), "the card stayed after Cancel")
    }

    func test4_aCardLeftByAKilledAppGoesAtTheNextStart() {
        openSession()
        startRecording()
        phone.app.terminate()
        phone.app.activate()
        XCTAssertTrue(phone.app.wait(for: .runningForeground, timeout: 30))
        Thread.sleep(forTimeInterval: 5)
        lock()
        XCTAssertFalse(cardShows(), "the card of the killed app stayed")
    }

    // MARK: Steps

    /// The first mic tap opens the app, which starts the session; back in the host it is ready.
    private func openSession() {
        let stop = phone.host.buttons["Stop dictating"].firstMatch
        for _ in 1...3 {
            phone.openKeyboard()
            phone.mic.tap()
            if stop.waitForExistence(timeout: 6) {
                stop.tap()
                Thread.sleep(forTimeInterval: 4)
                return
            }
        }
        XCTFail("no session:\n\(phone.host.debugDescription)")
    }

    private func startRecording() {
        phone.openKeyboard()
        phone.mic.tap()
        XCTAssertTrue(
            phone.host.buttons["Stop dictating"].firstMatch.waitForExistence(timeout: 10),
            "not recording")
    }

    private func cardShows() -> Bool {
        let ours = NSPredicate(
            format: "label CONTAINS 'Simple Voice' OR label BEGINSWITH 'Recording'")
        return phone.springboard.staticTexts.matching(ours).firstMatch.waitForExistence(timeout: 3)
            || stopOnCard.exists
    }

    /// XCTest has no public lock button; both selectors are XCUIDevice's own.
    private func lock() {
        press("pressLockButton")
        Thread.sleep(forTimeInterval: 2)
        // The second press wakes the screen, which stays locked.
        press("pressLockButton")
        Thread.sleep(forTimeInterval: 2)
    }

    private func unlock() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        phone.host.activate()
    }

    private func press(_ name: String) {
        let selector = NSSelectorFromString(name)
        XCTAssertTrue(XCUIDevice.shared.responds(to: selector), "XCUIDevice has no \(name)")
        XCUIDevice.shared.perform(selector)
    }

    private func keepScreen(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
