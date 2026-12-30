// FilePath: apps/mobile/ios-ui-tests/Tests/SetupUITests.swift
// A new user's way through setup, one step per test in name order, on a freshly erased simulator:
// each missing step must show its message in the keyboard, and nothing may crash.

import XCTest

@MainActor
final class SetupUITests: XCTestCase {
    private let phone = Phone()

    override func setUp() async throws { continueAfterFailure = false }

    func test1_theAppOpens() {
        phone.app.launch()
        let welcome = phone.app.staticTexts["Welcome to Simple Voice"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 60), "no welcome screen:\n\(phone.app.debugDescription)")
        phone.app.buttons["Skip setup"].tap()
        phone.app.buttons["Skip anyway"].tap()
        XCTAssertTrue(phone.app.buttons["Dictionary"].waitForExistence(timeout: 20))
    }

    func test2_withoutFullAccessTheMicSaysSo() {
        phone.app.activate()
        phone.openTab("Settings")
        let open = phone.app.buttons["Open settings"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 20), phone.app.debugDescription)
        open.tap()
        let keyboards = phone.settings.staticTexts["Keyboards"].firstMatch
        XCTAssertTrue(keyboards.waitForExistence(timeout: 30), phone.settings.debugDescription)
        keyboards.tap()
        phone.turnOn("Simple Voice")

        phone.openKeyboard()
        phone.expectStatus("Allow Full Access for Simple Voice")
        phone.mic.tap()
        phone.expectStatus("Allow Full Access for Simple Voice")
    }

    func test3_withoutAKeyTheMicSaysSoAndOpensTheApp() {
        phone.settings.activate()
        phone.turnOn("Allow Full Access")
        for alert in [phone.settings.alerts, phone.springboard.alerts] {
            let allow = alert.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        phone.host.terminate()

        phone.openKeyboard()
        phone.expectStatus("Add your Groq key in the Simple Voice app")
        phone.mic.tap()
        XCTAssertTrue(phone.app.wait(for: .runningForeground, timeout: 20), "the mic did not open the app")
        phone.openKeyboard()
        phone.expectStatus("Add your Groq key in the Simple Voice app")
    }

    func test4_theKeyScreenSavesAKey() {
        phone.app.activate()
        phone.openTab("Settings")
        let field = phone.app.secureTextFields["Groq API key"].firstMatch
        phone.scroll(to: field, in: phone.app)
        field.tap()
        field.typeText("simulator-key\n")
        let saved = phone.app.staticTexts["Key saved"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 30), phone.app.debugDescription)
        phone.openKeyboard()
        phone.expectStatus("Groq Whisper · online")
    }

    func test5_withoutTheMicrophoneTheMicSaysSo() {
        phone.openKeyboard()
        phone.mic.tap()
        let refuse = phone.springboard.alerts.buttons.element(boundBy: 0)
        XCTAssertTrue(refuse.waitForExistence(timeout: 30), "no microphone question:\n\(phone.app.debugDescription)")
        refuse.tap()
        phone.openKeyboard()
        phone.expectStatus("Allow the microphone for Simple Voice in Settings")
        phone.mic.tap()
        phone.openKeyboard()
        phone.expectStatus("Allow the microphone for Simple Voice in Settings")
    }
}
