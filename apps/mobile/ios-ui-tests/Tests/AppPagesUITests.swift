// FilePath: apps/mobile/ios-ui-tests/Tests/AppPagesUITests.swift
// Every step of the setup guide and every tab, with a picture of each in light and dark, to hold
// beside the desktop app (docs/internal/design.md). Needs a freshly erased simulator.

import XCTest

@MainActor
final class AppPagesUITests: XCTestCase {
    private let phone = Phone()
    private var app: XCUIApplication { phone.app }

    override func setUp() async throws { continueAfterFailure = false }

    private func shoot(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func walkGuide(_ look: String) {
        let steps = [
            "Choose a voice model", "Add the Simple Voice keyboard", "Allow Full Access",
            "Allow the microphone",
        ]
        XCTAssertTrue(
            app.staticTexts["Welcome to Simple Voice"].waitForExistence(timeout: 60),
            app.debugDescription)
        // XCUITest finds the page's text a moment before the web view paints it.
        Thread.sleep(forTimeInterval: 3)
        shoot("\(look)-setup-0-welcome")
        phone.tap(app.buttons["Get started"], until: app.staticTexts[steps[0]])
        for (index, step) in steps.enumerated() {
            XCTAssertTrue(app.staticTexts[step].waitForExistence(timeout: 10), app.debugDescription)
            shoot("\(look)-setup-\(index + 1)")
            let isLast = index + 1 == steps.count
            let next = isLast ? app.buttons["Dictionary"] : app.staticTexts[steps[index + 1]]
            // Below a long list of voice models the footer is out of sight.
            phone.scroll(to: app.buttons["Skip for now"], in: app)
            phone.tap(app.buttons["Skip for now"], until: app.buttons["Skip anyway"])
            phone.scroll(to: app.buttons["Skip anyway"], in: app)
            phone.tap(app.buttons["Skip anyway"], until: next)
        }
    }

    private func walkTabs(_ look: String) {
        for tab in ["History", "Insights", "Dictionary", "Settings"] {
            phone.openTab(tab)
            let title = app.staticTexts.matching(NSPredicate(format: "label == %@", tab))
            XCTAssertTrue(title.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
            shoot("\(look)-\(tab.lowercased())")
        }
    }

    func test1_theGuideAndTheTabsInLight() {
        app.launch()
        walkGuide("light")
        walkTabs("light")
    }

    func test2_theGuideAndTheTabsInDark() {
        app.launch()
        // The page can swallow a tap that lands while it is still laying out.
        phone.tap(app.buttons["Settings"], until: app.buttons["About and help"])
        phone.openSettings("Appearance")
        let dark = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Dark'")).firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 10), app.debugDescription)
        dark.tap()
        shoot("dark-appearance")
        app.buttons["Back to Settings"].tap()
        walkTabs("dark")
    }
}
