// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/ReadySessionTests.swift
// Whatever takes the microphone away, the session lasts for the time the user chose.

import Foundation
import XCTest

@testable import SvShared

private final class FakeMicrophone: SessionMicrophone {
    struct Refused: Error {}

    var running = false
    var refuses = false
    private(set) var starts = 0

    func start() throws {
        running = false
        if refuses { throw Refused() }
        starts += 1
        running = true
    }

    func stop() { running = false }
}

final class ReadySessionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let microphone = FakeMicrophone()
    private lazy var session = ReadySession(microphone: microphone)

    private func open() throws { try session.open(until: now.addingTimeInterval(3600)) }

    func testACallPausesTheSessionAndItGoesOnAfterwards() throws {
        try open()
        // The engine can still say it runs when iOS announces the call.
        session.lost()
        XCTAssertEqual(session.endsAt, now.addingTimeInterval(3600))
        try session.ensureMicrophone(now: now.addingTimeInterval(300))
        XCTAssertFalse(session.isCut)
        XCTAssertEqual(microphone.starts, 2)
    }

    func testAnotherAppsMicrophoneIsWaitedFor() throws {
        try open()
        microphone.running = false
        microphone.refuses = true
        XCTAssertThrowsError(try session.ensureMicrophone(now: now))
        XCTAssertTrue(session.isOpen)
        XCTAssertTrue(session.isCut)
        microphone.refuses = false
        try session.ensureMicrophone(now: now.addingTimeInterval(5))
        XCTAssertTrue(microphone.running)
        XCTAssertFalse(session.isCut)
    }

    func testAnAppClosedByIOSOrUpdatedGoesOnForTheTimeItHadLeft() throws {
        let left = now.addingTimeInterval(600)
        session.restore(until: left, now: now)
        XCTAssertFalse(microphone.running, "only an open app may start the microphone")
        try session.ensureMicrophone(now: now)
        XCTAssertTrue(microphone.running)
        XCTAssertEqual(session.endsAt, left)
    }

    func testTheMicrophoneIsNeverTakenBackAfterTheTime() throws {
        try open()
        session.lost()
        microphone.running = false
        XCTAssertThrowsError(try session.ensureMicrophone(now: now.addingTimeInterval(3600)))
        XCTAssertFalse(microphone.running)

        let old = ReadySession(microphone: microphone)
        old.restore(until: now.addingTimeInterval(-1), now: now)
        XCTAssertFalse(old.isOpen)
    }

    func testTurningOffLetsGoOfTheMicrophoneForGood() throws {
        try open()
        session.close()
        XCTAssertFalse(microphone.running)
        XCTAssertThrowsError(try session.ensureMicrophone(now: now))
        XCTAssertFalse(microphone.running)
    }

    func testARunningMicrophoneIsLeftAlone() throws {
        try open()
        try session.ensureMicrophone(now: now)
        try open()
        XCTAssertEqual(microphone.starts, 1)
    }

    /// The end travels through the status file as milliseconds.
    func testASessionUntilStoppedHasNoOtherEnd() throws {
        XCTAssertEqual(ReadySession.end(minutes: 15, now: now), now.addingTimeInterval(900))
        let end = ReadySession.end(minutes: 0, now: now)
        session.restore(until: Date(timeIntervalSince1970: end.timeIntervalSince1970 * 1000 / 1000), now: now)
        XCTAssertEqual(session.endsAt, ReadySession.untilStopped)
        let years = now.addingTimeInterval(10 * 365 * 86_400)
        XCTAssertEqual(SessionMoment(endsAt: end, maxSeconds: 300).step(now: years), .keep)
    }

    func testACrashWhileTheMicrophoneStartsIsNotRepeatedAtEveryLaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try SharedFiles.open(
            group: { AppGroupStore.open(container: folder) },
            keychain: { .failure(StorageFault(code: "K1")) }
        ).get()
        let left = SharedStatus.Session(endsAt: 1_800_000_000_000, aliveAt: 1_799_999_999_000)
        files.writeStatus(
            SharedStatus(
                line: "Ready", ready: true, needsKey: false, maxSeconds: 300, session: left, recording: nil,
                updatedAt: 1_799_999_999_000))
        XCTAssertEqual(files.takeSession(), left)
        // The app crashed here; this is its next launch.
        XCTAssertNil(files.takeSession())
        XCTAssertEqual(files.readStatus()?.line, "Ready")
    }
}
