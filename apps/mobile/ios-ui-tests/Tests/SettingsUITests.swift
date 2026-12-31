// FilePath: apps/mobile/ios-ui-tests/Tests/SettingsUITests.swift
// Every Settings page opens from its row and leads back, with a picture of each.

import XCTest

@MainActor
final class SettingsUITests: XCTestCase {
    private let phone = Phone()

    override func setUp() async throws { continueAfterFailure = false }

    func test1_everyPageOpensAndLeadsBack() {
        phone.app.launch()
        skipTheGuide()
        phone.openSettings()
        attach("first-page")
        let pages = [
            ["Language", "More languages"], ["Voice model"], ["Recording"], ["Text", "Style by app"],
            ["Keyboard", "Keyboard setup"], ["Appearance"], ["Privacy and keys"], ["About and help"],
        ]
        for path in pages {
            var parent = "Settings"
            for topic in path {
                let row = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", topic, "\(topic), ")
                let button = phone.app.buttons.matching(row).firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 20), "no \(topic):\n\(phone.app.debugDescription)")
                phone.scroll(to: button, in: phone.app)
                phone.tap(button, until: phone.app.buttons["Back to \(parent)"])
                attach(topic)
                parent = topic
            }
            for parent in path.dropLast().reversed() + ["Settings"] { goBack(to: parent) }
        }
    }

    private func goBack(to parent: String) {
        let back = phone.app.buttons["Back to \(parent)"]
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 10), "still on the page under \(parent)")
    }

    private func skipTheGuide() {
        let skip = phone.app.buttons["Skip setup"]
        guard skip.waitForExistence(timeout: 15) else { return }
        let skipAnyway = phone.app.buttons["Skip anyway"]
        phone.tap(skip, until: skipAnyway)
        phone.tap(skipAnyway, until: phone.app.buttons["Dictionary"])
    }

    private func attach(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
