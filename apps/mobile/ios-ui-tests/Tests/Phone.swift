// FilePath: apps/mobile/ios-ui-tests/Tests/Phone.swift
// The three apps a dictation touches, and the steps the tests share.

import XCTest

@MainActor
struct Phone {
    let app = XCUIApplication(bundleIdentifier: "dev.yuyudhan.simplevoice.mobile")
    let host = XCUIApplication(bundleIdentifier: "dev.yuyudhan.simplevoice.uitests.host")
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Apple's keyboard has a "Dictate" button too; only that one has the identifier `dictation`.
    var mic: XCUIElement { mic(in: host) }
    /// The same mic when the keyboard is open in the app itself.
    var appMic: XCUIElement { mic(in: app) }

    private func mic(in application: XCUIApplication) -> XCUIElement {
        let ours = NSPredicate(format: "label == 'Dictate' AND identifier != 'dictation'")
        return application.buttons.matching(ours).firstMatch
    }

    /// The globe sits at the bottom left; its label changes with the keyboard shown.
    func tapGlobe(in application: XCUIApplication) {
        application.coordinate(withNormalizedOffset: CGVector(dx: 0.095, dy: 0.963)).tap()
    }

    /// Opens the keyboard in the host's text field and switches to Simple Voice.
    func openKeyboard() {
        host.activate()
        let field = host.textFields["field"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the host app did not open")
        field.tap()
        // The keyboard takes a slow simulator a while to start, and a second tap would switch away again.
        for attempt in 0 ..< 5 {
            if mic.waitForExistence(timeout: attempt == 0 ? 4 : 20) {
                // iOS drops touches in the first moments of a keyboard that has just started.
                Thread.sleep(forTimeInterval: 1)
                return
            }
            let tip = host.buttons["Continue"]
            if tip.exists { tip.tap() }
            tapGlobe(in: host)
        }
        XCTFail("the Simple Voice keyboard did not open:\n\(host.debugDescription)")
    }

    /// Taps until `next` shows: the web view can swallow a tap that lands while it is still laying out.
    func tap(_ element: XCUIElement, until next: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 30), "no \(element):\n\(app.debugDescription)")
        // A button whose touch never ended stays pressed, and iOS then calls it a switch.
        let pressed = app.switches[element.label].firstMatch
        for _ in 0 ..< 5 {
            if let target = [element, pressed].first(where: \.exists) {
                target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            if next.waitForExistence(timeout: 10) { return }
        }
        XCTFail("\(next) did not show:\n\(app.debugDescription)")
    }

    /// Waits for the keyboard's status line.
    func expectStatus(_ line: String) {
        let status = host.buttons[line].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 20), "no \"\(line)\":\n\(host.debugDescription)")
    }

    /// Opens a tab of the app, which has already been launched.
    func openTab(_ name: String) {
        let tab = app.buttons[name].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no \(name) tab:\n\(app.debugDescription)")
        tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Opens pages of the app's Settings, each from the row on the page before. A row reads its name, then what
    /// is set now.
    func openSettings(_ topics: String...) {
        openTab("Settings")
        var page = "Settings"
        for topic in topics {
            let named = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", topic, "\(topic), ")
            tap(app.buttons.matching(named).firstMatch, until: app.buttons["Back to \(page)"])
            page = topic
        }
    }

    /// Scrolls the page until `element` can be tapped. XCUITest also calls an element hittable while the app's
    /// tab bar covers it; the tap then opens a tab.
    func scroll(to element: XCUIElement, in container: XCUIApplication) {
        let tabs = container.otherElements["Sections, navigation"]
        func canBeTapped() -> Bool {
            guard element.exists && element.isHittable else { return false }
            return !tabs.exists || element.frame.midY < tabs.frame.minY
        }
        for _ in 0 ..< 10 where !canBeTapped() { container.swipeUp() }
        XCTAssertTrue(canBeTapped(), "not on the page:\n\(container.debugDescription)")
    }

    /// Opens a row of the Settings page shown, scrolling down to it. Only rows count: a page's title
    /// and back button often carry the same words.
    func openRow(_ start: String) {
        let named = NSPredicate(format: "label BEGINSWITH %@", start)
        let labelled = settings.cells.matching(named).firstMatch
        let row = labelled.waitForExistence(timeout: 10) ? labelled : settings.cells.containing(named).firstMatch
        let shown = settings.frame.insetBy(dx: 0, dy: 130)
        for _ in 0 ..< 20 where !(row.exists && shown.contains(row.frame)) {
            let above = row.exists && row.frame.minY < shown.minY
            let middle = settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = middle.withOffset(CGVector(dx: 0, dy: above ? 250 : -250))
            middle.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        guard row.exists else {
            XCTFail("no \(start) row:\n\(settings.debugDescription)")
            return
        }
        let before = titleBars()
        func opened() -> Bool { titleBars().map { $0 != before } ?? false }
        // A slow simulator can lose a tap.
        for _ in 0 ..< 3 where !opened() && row.exists {
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let deadline = Date(timeIntervalSinceNow: 10)
            while !opened() && Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        }
        XCTAssertTrue(opened(), "\(start) opened nothing:\n\(settings.debugDescription)")
        Thread.sleep(forTimeInterval: 2)
        print("SETTINGS AFTER \(start):\n\(settings.debugDescription)")
    }

    /// The title and first button of every bar in Settings. Each page and sheet has its own, so they
    /// change when a row opens one or closes the sheet it is on.
    /// Nil when Settings cannot be read at the moment.
    private func titleBars() -> [String]? {
        func bars(in element: XCUIElementSnapshot) -> [String] {
            guard element.elementType == .navigationBar else { return element.children.flatMap(bars) }
            return ["\(element.identifier) \(firstButton(in: element) ?? "")"]
        }
        func firstButton(in element: XCUIElementSnapshot) -> String? {
            if element.elementType == .button { return element.label }
            return element.children.lazy.compactMap(firstButton).first
        }
        return (try? settings.snapshot()).map(bars)
    }

    /// Settings > General > Keyboard > Keyboards, from the first page of Settings.
    func openKeyboardsPage() {
        settings.terminate()
        settings.launch()
        for row in ["General", "Keyboard", "Keyboards"] { openRow(row) }
    }

    /// Turns on a switch in Settings; its row takes no tap, only the control at its end does.
    func turnOn(_ name: String) {
        let control = settings.switches[name].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 15), "no \(name) switch:\n\(settings.debugDescription)")
        // A tap while the page still slides in is lost.
        for _ in 0 ..< 3 where control.value as? String != "1" {
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            for alert in [settings.alerts, springboard.alerts] {
                let allow = alert.buttons["Allow"].firstMatch
                if allow.waitForExistence(timeout: 5) { allow.tap() }
            }
        }
        XCTAssertEqual(control.value as? String, "1", "\(name) stayed off:\n\(settings.debugDescription)")
    }

    /// XCTest has no public lock button; both selectors are XCUIDevice's own.
    func lock() {
        press("pressLockButton")
        Thread.sleep(forTimeInterval: 2)
        // The second press wakes the screen, which stays locked.
        press("pressLockButton")
        Thread.sleep(forTimeInterval: 2)
    }

    func unlock() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        host.activate()
    }

    private func press(_ name: String) {
        let selector = NSSelectorFromString(name)
        XCTAssertTrue(XCUIDevice.shared.responds(to: selector), "XCUIDevice has no \(name)")
        XCUIDevice.shared.perform(selector)
    }

    func isRunning(_ application: XCUIApplication) -> Bool {
        application.state == .runningForeground || application.state == .runningBackground
            || application.state == .runningBackgroundSuspended
    }
}
