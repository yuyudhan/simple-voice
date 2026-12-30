// FilePath: apps/mobile/ios-ui-tests/Tests/PillUITests.swift
// The voice bar's pill in every state (MB-18), light and dark, with a made-up voice. Needs the
// setup tests' Full Access; the app itself stays closed.

import XCTest

@MainActor
final class PillUITests: XCTestCase {
    private let phone = Phone()
    private var app: StandInApp?

    override func setUp() async throws {
        continueAfterFailure = false
        phone.app.terminate()
        phone.host.terminate()
        app = try StandInApp()
    }

    override func tearDown() async throws {
        app?.hush()
    }

    private var stop: XCUIElement { phone.host.buttons["Stop dictating"].firstMatch }
    private var cancel: XCUIElement { phone.host.descendants(matching: .any)["Cancel recording"].firstMatch }

    private func status(_ start: String) -> XCUIElement {
        phone.host.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func record(_ voice: @escaping StandInApp.Voice) throws {
        let app = try XCTUnwrap(app)
        app.ready()
        phone.mic.tap()
        app.answer(.start, .recording)
        app.speak(voice)
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "not recording:\n\(phone.host.debugDescription)")
        XCTAssertTrue(status("Recording").exists)
    }

    private func walkThrough(_ look: String) throws {
        let app = try XCTUnwrap(app)
        app.ready()
        phone.host.launchArguments = ["-" + look]
        phone.openKeyboard()
        phone.expectStatus("Groq Whisper · online")
        shoot("\(look)-1-ready")

        try record(StandInApp.silence)
        Thread.sleep(forTimeInterval: 1.5)
        shoot("\(look)-2-silence")
        app.speak(StandInApp.speech)
        Thread.sleep(forTimeInterval: 1.5)
        for index in 1 ... 3 { shoot("\(look)-3-voice-\(index)") }
        app.hear("and the newest words stay in view while the start of a long sentence is cut")
        Thread.sleep(forTimeInterval: 1)
        shoot("\(look)-3-words")
        app.hear("")
        XCTAssertTrue(cancel.isHittable, "no way to cancel")
        XCTAssertTrue(stop.isHittable, "no way to finish")

        stop.tap()
        app.hush()
        XCTAssertTrue(status("Transcribing").waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shoot("\(look)-4-working")
        app.answer(.stop, .text, text: "The bars follow the voice. ")
        XCTAssertTrue(status("Done").waitForExistence(timeout: 2))
        shoot("\(look)-5-done")
        phone.expectStatus("Groq Whisper · online")
        let typed = NSPredicate(format: "value CONTAINS 'The bars follow the voice.'")
        wait(for: [expectation(for: typed, evaluatedWith: phone.host.textFields["field"])], timeout: 5)

        try record(StandInApp.speech)
        stop.tap()
        app.hush()
        app.answer(.stop, .error, message: "Groq did not answer")
        XCTAssertTrue(status("Groq did not answer").waitForExistence(timeout: 2))
        shoot("\(look)-6-error")
        phone.expectStatus("Groq Whisper · online")

        try record(StandInApp.speech)
        cancel.tap()
        app.hush()
        XCTAssertTrue(status("Cancelled").waitForExistence(timeout: 2))
        shoot("\(look)-7-cancelled")
        phone.expectStatus("Groq Whisper · online")
    }

    func test1_everyStateInLight() throws { try walkThrough("light") }

    func test2_everyStateInDark() throws { try walkThrough("dark") }
}
