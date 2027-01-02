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
        phone.unlock()
        XCUIDevice.shared.appearance = .light
    }

    func test1_aReadySessionShowsNothing() {
        openSession()
        phone.lock()
        keepScreen("ready")
        XCTAssertFalse(
            cardShows(), "a card without a recording:\n\(phone.springboard.debugDescription)")
    }

    func test2_aRecordingShowsACardUntilItIsStopped() {
        openSession()
        for (name, look) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            XCUIDevice.shared.appearance = look
            startRecording()
            openAppWhileRecording()
            phone.lock()
            XCTAssertTrue(
                stopOnCard.waitForExistence(timeout: 30),
                "no card:\n\(phone.springboard.debugDescription)")
            keepScreen("recording-\(name)")
            stopFromCard(name)
            XCTAssertFalse(cardShows(), "the card stayed after the recording")
            keepScreen("stopped-\(name)")
            phone.unlock()
        }
    }

    func test3_aCancelledRecordingTakesItsCardAlong() {
        openSession()
        startRecording()
        openAppWhileRecording()
        phone.lock()
        XCTAssertTrue(stopOnCard.waitForExistence(timeout: 30), "no card to take along")
        phone.unlock()
        phone.host.textFields["field"].tap()
        let stop = phone.host.buttons["Stop dictating"].firstMatch
        // iOS may show its own keyboard first; the globe at the bottom left brings ours.
        for _ in 0 ..< 5 where !stop.waitForExistence(timeout: 4) {
            phone.host.coordinate(withNormalizedOffset: CGVector(dx: 0.095, dy: 0.963)).tap()
        }
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the recording did not go on")
        phone.host.descendants(matching: .any)["Cancel recording"].firstMatch.tap()
        phone.lock()
        XCTAssertFalse(cardShows(), "the card stayed after Cancel")
    }

    func test4_aCardLeftByAKilledAppGoesAtTheNextStart() {
        openSession()
        startRecording()
        openAppWhileRecording()
        phone.app.terminate()
        phone.app.activate()
        XCTAssertTrue(phone.app.wait(for: .runningForeground, timeout: 30))
        Thread.sleep(forTimeInterval: 5)
        phone.lock()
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
            // A busy Mac can take longer than that to start the app.
            if !phone.isRunning(phone.app) { _ = phone.app.wait(for: .runningForeground, timeout: 30) }
        }
        XCTFail("no session:\n\(phone.host.debugDescription)")
    }

    private func startRecording() {
        phone.openKeyboard()
        phone.mic.tap()
        XCTAssertTrue(
            phone.host.buttons["Stop dictating"].firstMatch.waitForExistence(timeout: 30),
            "not recording")
    }

    /// iOS refuses a card to an app that is not in front, so a recording made from the keyboard has
    /// none until Simple Voice is opened; the app asks again every 5 seconds.
    private func openAppWhileRecording() {
        phone.app.activate()
        XCTAssertTrue(phone.app.wait(for: .runningForeground, timeout: 30))
        Thread.sleep(forTimeInterval: 8)
    }

    /// Taps the card's stop button and prints how long the card stayed. GitHub's Macs can take over 30
    /// seconds to hand the tap to the app, so the workflow allows more there and lists the times.
    private func stopFromCard(_ look: String) {
        let limit = ProcessInfo.processInfo.environment["CARD_STOP_LIMIT"].flatMap(Double.init) ?? 30
        let start = Date()
        stopOnCard.tap()
        let gone = stopOnCard.waitForNonExistence(timeout: limit)
        let seconds = String(format: "%.1f", Date().timeIntervalSince(start))
        print("\nCARD STOP \(look) \(gone ? "gone" : "stayed") \(seconds) s, limit \(Int(limit)) s")
        XCTAssertTrue(gone, "the card stayed after the recording")
    }

    private func cardShows() -> Bool {
        let ours = NSPredicate(
            format: "label CONTAINS 'Simple Voice' OR label BEGINSWITH 'Recording'")
        return phone.springboard.staticTexts.matching(ours).firstMatch.waitForExistence(timeout: 3)
            || stopOnCard.exists
    }

    private func keepScreen(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
