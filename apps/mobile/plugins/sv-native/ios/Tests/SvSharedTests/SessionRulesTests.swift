// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/SessionRulesTests.swift
// A session holds the microphone only while it is wanted.

import Foundation
import XCTest

@testable import SvShared

final class SessionRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func moment(endsIn seconds: TimeInterval, locked: Bool = false) -> SessionMoment {
        SessionMoment(endsAt: now.addingTimeInterval(seconds), maxSeconds: 300, locked: locked)
    }

    func testAnIdleSessionRunsUntilItsTimeIsUp() {
        XCTAssertEqual(moment(endsIn: 1).step(now: now), .keep)
        XCTAssertEqual(moment(endsIn: 0).step(now: now), .end)
        XCTAssertEqual(moment(endsIn: -3600).step(now: now), .end)
    }

    func testLockingThePhoneEndsAnIdleSession() {
        XCTAssertEqual(moment(endsIn: 600, locked: true).step(now: now), .end)
    }

    func testARecordingGoesOnWhenThePhoneLocksOrTheTimeIsUp() {
        var recording = moment(endsIn: -1, locked: true)
        recording.recordingSince = now.addingTimeInterval(-20)
        XCTAssertEqual(recording.step(now: now), .keep)
    }

    func testTheSessionEndsOnceTheTextOfALockedRecordingIsDelivered() {
        var delivering = moment(endsIn: 600, locked: true)
        delivering.deliveringSince = now.addingTimeInterval(-3)
        XCTAssertEqual(delivering.step(now: now), .keep)
        delivering.deliveringSince = nil
        XCTAssertEqual(delivering.step(now: now), .end)
    }

    func testATextThatNeverComesDoesNotHoldTheMicrophone() {
        var delivering = moment(endsIn: 600, locked: true)
        delivering.deliveringSince = now.addingTimeInterval(-120)
        XCTAssertEqual(delivering.step(now: now), .end)
    }

    func testARecordingNobodyStopsIsFinished() {
        var recording = moment(endsIn: 600)
        recording.recordingSince = now.addingTimeInterval(-304)
        XCTAssertEqual(recording.step(now: now), .keep)
        recording.recordingSince = now.addingTimeInterval(-305)
        XCTAssertEqual(recording.step(now: now), .finishRecording)
    }
}
