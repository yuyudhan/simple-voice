// FilePath: apps/mobile/ios-ui-tests/Tests/ViewsUITests.swift
// The keyboard's three views (MB-14, MB-16) and what each Developer key does to an ordinary field
// and to one that reads keys like a terminal (MB-17). Runs after setup allowed Full Access.

import XCTest

@MainActor
final class ViewsUITests: XCTestCase {
    private let phone = Phone()
    private var host: XCUIApplication { phone.host }
    private var editor: XCUIElement { host.textViews["editor"] }
    private var terminal: XCUIElement { host.descendants(matching: .any)["terminal"].firstMatch }

    override func setUp() async throws {
        continueAfterFailure = false
        host.terminate()
    }

    override func tearDown() async throws {
        XCUIDevice.shared.appearance = .light
        XCUIDevice.shared.orientation = .portrait
    }

    private func key(_ label: String) -> XCUIElement {
        host.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func press(_ labels: String...) {
        for label in labels {
            XCTAssertTrue(key(label).waitForExistence(timeout: 10), "no \(label) key:\n\(host.debugDescription)")
            key(label).tap()
        }
    }

    private func open(_ mode: String, in field: XCUIElement) {
        phone.openKeyboard()
        field.tap()
        if !key("Fold keyboard").waitForExistence(timeout: 3) { press("Open full keyboard") }
        if key(mode + " mode").waitForExistence(timeout: 2) { press(mode + " mode") }
        XCTAssertTrue(key("Fold keyboard").waitForExistence(timeout: 10))
    }

    private func fold() {
        press("Fold keyboard")
        XCTAssertTrue(key("Open full keyboard").waitForExistence(timeout: 10))
    }

    private func shoot(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func expect(_ element: XCUIElement, _ value: String) {
        let shown = NSPredicate(format: "label == %@ OR value == %@", value, value)
        let done = expectation(for: shown, evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed, host.debugDescription)
    }

    func test1_oneButtonOpensAndFoldsAndTheChoiceStays() {
        phone.openKeyboard()
        if key("Fold keyboard").exists { fold() }
        XCTAssertFalse(key("q").exists, "the voice bar shows letters")
        let opener = key("Open full keyboard").frame
        press("Open full keyboard")
        XCTAssertTrue(key("q").waitForExistence(timeout: 10))
        XCTAssertTrue(phone.mic.isHittable)
        XCTAssertEqual(key("Fold keyboard").frame.minX, opener.minX, accuracy: 1)
        press("Developer mode")
        XCTAssertTrue(key("Control C").waitForExistence(timeout: 10))
        XCTAssertTrue(phone.mic.isHittable)

        host.terminate()
        phone.openKeyboard()
        XCTAssertTrue(key("Control C").waitForExistence(timeout: 10), "the view was not remembered")
        press("English mode")
        XCTAssertTrue(key("Control C").waitForNonExistence(timeout: 10))
        XCTAssertTrue(key("q").exists)
        fold()
        XCTAssertFalse(key("q").exists)
        XCTAssertTrue(phone.mic.isHittable)
    }

    func test2_aTerminalGetsEveryKey() {
        open("Developer", in: terminal)
        press("Escape", "Tab", "Control C", "Control X", "Control Z", "Control S", "Control Q", "Control D")
        expect(terminal, "1b 09 03 18 1a 13 11 04")
        press("Control", "a", "a", "Up arrow", "Left arrow", "Return")
        // A slow simulator holds a tap long enough for an arrow to repeat.
        let sent = "1b 09 03 18 1a 13 11 04 01 61( 1b 5b 41)+( 1b 5b 44)+ 0a"
        let done = expectation(for: NSPredicate(format: "label MATCHES %@", sent), evaluatedWith: terminal)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed, host.debugDescription)
        fold()
    }

    func test3_anOrdinaryFieldKeepsNoControlCharacter() {
        open("Developer", in: editor)
        press("a", "Escape")
        XCTAssertTrue(key("Escape works only in terminal apps").waitForExistence(timeout: 5), host.debugDescription)
        press("Control S")
        XCTAssertTrue(key("Ctrl+S works only in terminal apps").waitForExistence(timeout: 5), host.debugDescription)
        press("Control C")
        XCTAssertTrue(key("Select the text to copy first").waitForExistence(timeout: 5), host.debugDescription)
        press("Tab", "b")
        expect(editor, "a\tb")
        fold()
    }

    func test4_arrowsMoveBetweenLines() {
        open("Developer", in: editor)
        press("a", "b", "c", "Return", "d", "e", "f", "Left arrow", "Up arrow", "x")
        expect(editor, "abxc\ndef")
        press("Down arrow", "y")
        expect(editor, "abxc\ndefy")
        press("Right arrow")
        XCTAssertTrue(key("End of the text").waitForExistence(timeout: 5), host.debugDescription)
        fold()
    }

    func test5_cutCopyAndPasteTheSelection() {
        open("Developer", in: editor)
        press("a", "b", "c")
        editor.doubleTap()
        press("Control S")
        expect(editor, "abc")
        press("Control C")
        XCTAssertTrue(key("Copied").waitForExistence(timeout: 5), host.debugDescription)
        press("Control X")
        expect(editor, "")
        press("Control V")
        let allow = phone.springboard.buttons["Allow Paste"].firstMatch
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        expect(editor, "abc")
        fold()
    }

    func test6_everyViewInLightAndDark() {
        for appearance in [XCUIDevice.Appearance.light, .dark] {
            let name = appearance == .dark ? "dark" : "light"
            XCUIDevice.shared.appearance = appearance
            phone.openKeyboard()
            shoot("small-\(name)")
            open("English", in: host.textFields["field"])
            shoot("english-\(name)")
            press("Developer mode", "Control")
            shoot("developer-\(name)")
            press("Control on")
            fold()
        }
        open("Developer", in: host.textFields["field"])
        XCUIDevice.shared.orientation = .landscapeLeft
        shoot("developer-landscape")
        XCTAssertTrue(key("Control D").isHittable)
        XCUIDevice.shared.orientation = .portrait
        press("English mode")
        fold()
    }
}
