// FilePath: apps/mobile/ios-ui-tests/Tests/VoiceModelUITests.swift
// Chooses a voice model as a user does, then transcribes a kept recording with it while the app
// cannot reach any network. Run by voice-models.sh, which puts the recording there and passes the
// model's name and the library that cuts the app off.

import XCTest

@MainActor
final class VoiceModelUITests: XCTestCase {
    private let phone = Phone()
    private let environment = ProcessInfo.processInfo.environment

    override func setUp() async throws { continueAfterFailure = false }

    func test1_theModelDownloadsAndIsChosen() throws {
        let name = try XCTUnwrap(environment["MODEL"])
        phone.app.launch()
        phone.openSettings("Voice model")
        // The row reads its maker, name and facts as one label; its value says whether it is chosen.
        let row = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] 'accuracy'", name)
        let title = phone.app.descendants(matching: .any).matching(row).element(boundBy: 0)
        XCTAssertTrue(title.waitForExistence(timeout: 30), "no \(name):\n\(phone.app.debugDescription)")
        phone.scroll(to: title, in: phone.app)
        title.tap()
        // The keyboard's line comes from the same status; the script reads the saved choice.
        let failed = phone.app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'failed'")).firstMatch
        XCTAssertFalse(failed.waitForExistence(timeout: 5), "\(phone.app.debugDescription)")
        let busy = phone.app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Downloading'")).firstMatch
        XCTAssertTrue(busy.waitForNonExistence(timeout: 1500), "\(phone.app.debugDescription)")
        attach("chosen")
    }

    func test2_aRecordingIsTranscribedWithoutANetwork() throws {
        phone.app.launchEnvironment["DYLD_INSERT_LIBRARIES"] = try XCTUnwrap(environment["NO_NETWORK"])
        phone.app.launch()
        phone.openTab("History")
        // Twice: the first run loads the model, the second finds it loaded.
        for run in 1 ... 2 {
            let retry = phone.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Retry'")).firstMatch
            XCTAssertTrue(retry.waitForExistence(timeout: 30), "no Retry:\n\(phone.app.debugDescription)")
            let left = phone.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Retry'")).count
            retry.tap()
            let fewer = NSPredicate { _, _ in
                MainActor.assumeIsolated {
                    self.phone.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Retry'")).count < left
                }
            }
            wait(for: [expectation(for: fewer, evaluatedWith: nil)], timeout: 300)
            attach("transcribed-\(run)")
        }
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
