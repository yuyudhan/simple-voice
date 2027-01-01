// FilePath: apps/mobile/ios-ui-tests/Tests/DictionaryUITests.swift
// The dictionary leaves and comes back as a file, through the phone's real file picker and from the Files app.

import XCTest

@MainActor
final class DictionaryUITests: XCTestCase {
    private let phone = Phone()
    private let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
    private var app: XCUIApplication { phone.app }

    override func setUp() async throws { continueAfterFailure = false }

    func test1_anExportedDictionaryImportsBack() {
        openDictionary()
        add("Sienzo", writtenAs: nil)
        add("sienso", writtenAs: "Sienzo")
        app.buttons["Export…"].tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30), app.debugDescription)
        save.tap()
        expectToast("Exported 2 entries")
        attach("exported")

        for entry in ["Sienzo", "sienso"] {
            phone.tap(app.buttons["Delete “\(entry)”"], until: app.buttons["Remove"])
            app.buttons["Remove"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Delete “\(entry)”"].waitForNonExistence(timeout: 10))
        }
        importFile()
        expectToast("Imported 2 entries")
        XCTAssertTrue(app.buttons["Delete “sienso”"].exists, app.debugDescription)
        Thread.sleep(forTimeInterval: 6)
        importFile()
        expectToast("Imported 0 entries, skipped 2 already in your dictionary")
        attach("imported")
    }

    /// The way an AirDropped list takes too: iOS hands the app a copy of the file. Uses the file test1 saved.
    func test2_aListOpenedFromFilesIsAddedAfterAYes() {
        openDictionary()
        for entry in ["Sienzo", "sienso"] where app.buttons["Delete “\(entry)”"].exists {
            phone.tap(app.buttons["Delete “\(entry)”"], until: app.buttons["Remove"])
            app.buttons["Remove"].firstMatch.tap()
        }
        for isRunning in [true, false] {
            if !isRunning { app.terminate() }
            shareFromFiles()
            XCTAssertTrue(app.staticTexts["Add to your dictionary?"].waitForExistence(timeout: 40), app.debugDescription)
            attach(isRunning ? "asks" : "asks-after-a-cold-start")
            app.buttons["Add"].firstMatch.tap()
            expectToast(isRunning ? "Added 2" : "Added 0, 2 already there")
            XCTAssertTrue(app.buttons["Delete “sienso”"].waitForExistence(timeout: 10), app.debugDescription)
        }
    }

    // MARK: Steps

    private func shareFromFiles() {
        files.terminate()
        files.launch()
        let file = files.cells.matching(NSPredicate(format: "label BEGINSWITH 'simple-voice-dictionary'")).firstMatch
        if !file.waitForExistence(timeout: 10) {
            for place in ["Browse", "On My iPhone"] {
                let button = files.descendants(matching: .any).matching(NSPredicate(format: "label == %@", place))
                if button.firstMatch.waitForExistence(timeout: 5), !file.exists { button.firstMatch.tap() }
            }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 20), files.debugDescription)
        onScreen(file).press(forDuration: 1.5)
        let share = files.buttons["Share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), files.debugDescription)
        // The menu slides in; its rows take a tap once they rest.
        Thread.sleep(forTimeInterval: 1)
        onScreen(share).tap()
        let target = files.cells["Simple Voice"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 20), files.debugDescription)
        target.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 40), files.debugDescription)
    }

    /// The middle of `element`, touched through the home screen. An animation in Files never ends while
    /// its menu is open, and XCTest waits 60 seconds for it around every touch it sends to Files itself.
    private func onScreen(_ element: XCUIElement) -> XCUICoordinate {
        let frame = element.frame
        return phone.springboard.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
    }

    private func openDictionary() {
        app.launch()
        let skip = app.buttons["Skip setup"]
        if skip.waitForExistence(timeout: 15) {
            phone.tap(skip, until: app.buttons["Skip anyway"])
            phone.tap(app.buttons["Skip anyway"], until: app.buttons["Dictionary"])
        }
        phone.openTab("Dictionary")
        XCTAssertTrue(app.buttons["Import…"].waitForExistence(timeout: 10), app.debugDescription)
    }

    private func add(_ phrase: String, writtenAs replacement: String?) {
        app.buttons["Add word"].tap()
        if let replacement {
            app.switches["Replace what I say"].firstMatch.tap()
            write(phrase, in: "When I say")
            write(replacement, in: "Write it as")
        } else {
            write(phrase, in: "Word or phrase")
        }
        app.typeText("\n")
        // The keyboard lies over the dialog's buttons; a tap beside the fields puts it away.
        XCTAssertTrue(app.staticTexts["Added “"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["Add to dictionary"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10), app.debugDescription)
        phone.tap(app.buttons["Done"].firstMatch, until: app.buttons["Delete “\(phrase)”"])
    }

    private func write(_ text: String, in field: String) {
        let box = app.textFields[field].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10), app.debugDescription)
        box.tap()
        box.typeText(text)
    }

    private func importFile() {
        app.buttons["Import…"].tap()
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'simple-voice-dictionary'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 30), app.debugDescription)
        file.tap()
    }

    private func expectToast(_ text: String) {
        let toast = app.staticTexts[text].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 15), "no \"\(text)\":\n\(app.debugDescription)")
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
