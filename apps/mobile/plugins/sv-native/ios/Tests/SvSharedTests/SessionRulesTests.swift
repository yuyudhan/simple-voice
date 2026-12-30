// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/SessionRulesTests.swift
// A session holds the microphone only while it is wanted.

import Foundation
import XCTest

@testable import SvShared

final class SessionRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func moment(endsIn seconds: TimeInterval) -> SessionMoment {
        SessionMoment(endsAt: now.addingTimeInterval(seconds), maxSeconds: 300)
    }

    func testAnIdleSessionRunsUntilItsTimeIsUp() {
        XCTAssertEqual(moment(endsIn: 1).step(now: now), .keep)
        XCTAssertEqual(moment(endsIn: 0).step(now: now), .end)
        XCTAssertEqual(moment(endsIn: -3600).step(now: now), .end)
    }

    func testARecordingGoesOnWhenTheTimeIsUp() {
        var recording = moment(endsIn: -1)
        recording.recordingSince = now.addingTimeInterval(-20)
        XCTAssertEqual(recording.step(now: now), .keep)
    }

    func testTheSessionEndsOnceTheLastTextIsDelivered() {
        var delivering = moment(endsIn: -1)
        delivering.deliveringSince = now.addingTimeInterval(-3)
        XCTAssertEqual(delivering.step(now: now), .keep)
        delivering.deliveringSince = nil
        XCTAssertEqual(delivering.step(now: now), .end)
    }

    func testATextThatNeverComesDoesNotHoldTheMicrophone() {
        var delivering = moment(endsIn: -1)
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
