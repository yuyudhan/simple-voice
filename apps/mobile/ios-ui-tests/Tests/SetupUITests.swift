// FilePath: apps/mobile/ios-ui-tests/Tests/SetupUITests.swift
// A new user's way through setup, one step per test in name order, on a freshly erased simulator:
// each missing step must show its message in the keyboard, and nothing may crash.

import XCTest

@MainActor
final class SetupUITests: XCTestCase {
    private let phone = Phone()

    // One run on a runner is slow to get, so it reports everything that is wrong.
    override func setUp() async throws { continueAfterFailure = true }

    func test1_theAppOpens() {
        phone.app.launch()
        let welcome = phone.app.staticTexts["Welcome to Simple Voice"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 60), "no welcome screen:\n\(phone.app.debugDescription)")
        let skipAnyway = phone.app.buttons["Skip anyway"]
        phone.tap(phone.app.buttons["Skip setup"], until: skipAnyway)
        phone.tap(skipAnyway, until: phone.app.buttons["Dictionary"])
    }

    func test2_withoutFullAccessTheMicSaysSo() {
        phone.openKeyboardsPage()
        phone.openRow("Add New Keyboard")
        phone.openRow("Simple Voice")

        phone.openKeyboard()
        phone.expectStatus("Allow Full Access for Simple Voice")
        phone.mic.tap()
        phone.expectStatus("Allow Full Access for Simple Voice")
    }

    /// iPhone tells only the keyboard about Full Access, so the app's own step has a field to open it in.
    func test3_fullAccessTurnsToDoneInTheApp() {
        phone.openKeyboardsPage()
        phone.openRow("Simple Voice")
        phone.turnOn("Allow Full Access")
        phone.app.activate()
        phone.openSettings("Keyboard", "Keyboard setup")
        let check = phone.app.textFields["Check Full Access"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 30), "no field:\n\(phone.app.debugDescription)")
        phone.scroll(to: check, in: phone.app)
        check.tap()
        // Apple's keyboard may open first; its globe key goes on to ours, as the step says to do.
        let next = phone.app.buttons["Next keyboard"].firstMatch
        for _ in 0 ..< 5 where !phone.appMic.exists {
            // iOS explains its own keyboard once, over the globe key.
            let tip = phone.app.buttons["Continue"].firstMatch
            if tip.exists { tip.tap() }
            // By its place: the key goes away at once when the step turns to done.
            if next.waitForExistence(timeout: 5) { phone.tapGlobe(in: phone.app) }
            if phone.appMic.waitForExistence(timeout: 5) || !check.exists { break }
        }
        XCTAssertTrue(check.waitForNonExistence(timeout: 30), "not done:\n\(phone.app.debugDescription)")
    }

    func test4_withoutAVoiceModelTheMicSaysSoAndOpensTheApp() {
        phone.host.terminate()

        phone.openKeyboard()
        phone.expectStatus("Choose a voice model in the Simple Voice app")
        phone.mic.tap()
        XCTAssertTrue(phone.app.wait(for: .runningForeground, timeout: 20), "the mic did not open the app")
        phone.openKeyboard()
        phone.expectStatus("Choose a voice model in the Simple Voice app")
    }

    /// Every voice model is offered: a build once shipped without those that run on the phone.
    func test5_theModelsAreOfferedAndGroqTakesAKey() {
        phone.app.activate()
        phone.openSettings("Voice model")
        let groq = voiceModel("Groq Whisper")
        XCTAssertTrue(groq.waitForExistence(timeout: 30), phone.app.debugDescription)
        for name in ["Apple Speech", "Fluid Speech Pico", "TinyASR", "Indic (Hinglish)", "Parakeet TDT v3"] {
            XCTAssertTrue(voiceModel(name).exists, "no \(name):\n\(phone.app.debugDescription)")
        }
        phone.scroll(to: groq, in: phone.app)
        groq.tap()
        let field = phone.app.secureTextFields["Groq API key"].firstMatch
        phone.scroll(to: field, in: phone.app)
        field.tap()
        field.typeText("simulator-key\n")
        let saved = phone.app.staticTexts["Key saved"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 30), phone.app.debugDescription)
        phone.openKeyboard()
        phone.expectStatus("Groq Whisper · online")
    }

    func test6_withoutTheMicrophoneTheMicSaysSo() {
        phone.openKeyboard()
        phone.mic.tap()
        let refuse = phone.springboard.alerts.buttons.element(boundBy: 0)
        XCTAssertTrue(refuse.waitForExistence(timeout: 30), "no microphone question:\n\(phone.app.debugDescription)")
        // A tap while the question still appears is lost, and XCTest then answers "Allow" by itself.
        for _ in 0 ..< 3 where refuse.exists {
            refuse.tap()
            _ = refuse.waitForNonExistence(timeout: 5)
        }
        phone.openKeyboard()
        phone.expectStatus("Allow the microphone for Simple Voice in Settings")
        phone.mic.tap()
        phone.openKeyboard()
        phone.expectStatus("Allow the microphone for Simple Voice in Settings")
    }

    /// A model's row reads its maker, name and facts as one label.
    private func voiceModel(_ name: String) -> XCUIElement {
        let row = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] 'accuracy'", name)
        return phone.app.descendants(matching: .any).matching(row).firstMatch
    }
}
