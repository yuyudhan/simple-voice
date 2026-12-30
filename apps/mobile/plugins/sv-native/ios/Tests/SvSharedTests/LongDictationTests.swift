// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/LongDictationTests.swift
// A long dictation keeps the app awake until it is written down, and a keyboard opened again finds it.

import Foundation
import XCTest

@testable import SvShared

final class LongDictationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testALongRecordingHasLongerToBeWrittenDown() {
        var moment = SessionMoment(endsAt: now, maxSeconds: 1800)
        moment.deliveringSince = now.addingTimeInterval(-600)
        XCTAssertEqual(moment.step(now: now), .end)
        moment.deliveringSeconds = 900
        XCTAssertEqual(moment.step(now: now), .keep)
        moment.deliveringSince = now.addingTimeInterval(-1020)
        XCTAssertEqual(moment.step(now: now), .end)
    }

    func testAKeyboardReadsWhatAnotherOneLeft() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let open = {
            try SharedFiles.open(
                group: { AppGroupStore.open(container: folder) },
                keychain: { .failure(StorageFault(code: "K1")) }
            ).get()
        }
        var status = SharedStatus(
            line: "Ready", ready: true, needsKey: false, maxSeconds: 1800, session: nil,
            recording: .init(startedAt: 5, requestId: "first"), updatedAt: 6)
        status.unsentId = 7
        let app = try open()
        app.writeStatus(status)
        app.liveWords = "so far"
        let keyboard = try open()
        XCTAssertEqual(keyboard.readStatus(), status)
        XCTAssertEqual(keyboard.liveWords, "so far")
    }

    /// An app and a keyboard of different versions run side by side for a moment after an update.
    func testAStatusWithoutTheNewValuesStillReads() throws {
        let old = #"{"line":"Ready","ready":true,"needsKey":false,"maxSeconds":300,"updatedAt":1,"recording":{"startedAt":5}}"#
        let status = try JSONDecoder().decode(SharedStatus.self, from: Data(old.utf8))
        XCTAssertNil(status.recording?.requestId)
        XCTAssertNil(status.unsentId)
    }
}
