// FilePath: apps/mobile/ios-ui-tests/RecorderTests/WaitingRecorderTests.swift
// While the microphone only waits for the keyboard its sound goes nowhere, and a stopped audio service
// is left alone.

import AVFoundation
import SvShared
import XCTest

final class WaitingRecorderTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testSoundOutsideARecordingIsDropped() throws {
        let recorder = Recorder()
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let loud = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        loud.frameLength = 4800
        for index in 0 ..< 4800 { loud.floatChannelData?[0][index] = index % 2 == 0 ? 0.5 : -0.5 }
        var heard = 0
        recorder.onSound = { heard += $0.count }
        try recorder.expect(format)

        recorder.receive(loud)
        XCTAssertEqual(heard, 0)
        XCTAssertEqual(recorder.levels, VoiceLevels())

        try recorder.begin(to: folder.appendingPathComponent("said.wav"))
        recorder.receive(loud)
        let said = try XCTUnwrap(recorder.finish())
        let size = try Data(contentsOf: said.url).count
        let before = heard
        XCTAssertGreaterThan(before, 0)

        recorder.receive(loud)
        XCTAssertEqual(heard, before)
        XCTAssertEqual(try Data(contentsOf: said.url).count, size)
    }

    func testAStoppedAudioServiceIsNotCalled() {
        let recorder = Recorder()
        recorder.serviceLost()
        XCTAssertFalse(recorder.running)
        XCTAssertThrowsError(try recorder.start()) { error in
            guard case RecorderError.serviceDown = error else { return XCTFail("\(error)") }
        }
    }
}
