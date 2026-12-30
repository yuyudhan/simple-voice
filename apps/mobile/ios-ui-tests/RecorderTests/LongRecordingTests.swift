// FilePath: apps/mobile/ios-ui-tests/RecorderTests/LongRecordingTests.swift
// Fifteen minutes of made-up words go through the recorder as iOS hands it sound, in pieces of a tenth
// of a second, with pauses and two changes of microphone. Every word must be in the file once, whole
// and in order, and the app's memory must not grow with the recording.

import AVFoundation
import SvShared
import XCTest

final class LongRecordingTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A word is 0.4 s of one tone out of these; its neighbours always have others.
    private static let tones = (0 ..< 16).map { 300.0 + Double($0) * 50 }
    private static func tone(ofWord index: Int) -> Int { index * 7 % tones.count }
    private static func pause(afterWord index: Int) -> Double {
        index % 50 == 49 ? [2.0, 10, 30][index / 50 % 3] : 0.2
    }

    /// Plays `words` at `rate` into the recorder.
    private func speak(_ words: Range<Int>, at rate: Double, into recorder: Recorder) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        try recorder.expect(format)
        let spoken = Self.tones.map { tone in
            (0 ..< Int(rate * 0.4)).map { Float(0.3 * sin(Double($0) / rate * tone * 2 * .pi)) }
        }
        var waiting: [Float] = []
        let piece = Int(rate / 10)
        for index in words {
            waiting += spoken[Self.tone(ofWord: index)]
            waiting += [Float](repeating: 0, count: Int(rate * Self.pause(afterWord: index)))
            while waiting.count >= piece || (index == words.upperBound - 1 && !waiting.isEmpty) {
                let count = min(piece, waiting.count)
                try hand(Array(waiting.prefix(count)), format: format, to: recorder)
                waiting.removeFirst(count)
            }
        }
    }

    private func hand(_ samples: [Float], format: AVAudioFormat, to recorder: Recorder) throws {
        let buffer = try XCTUnwrap(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { buffer.floatChannelData?[0].update(from: base, count: samples.count) }
        }
        recorder.receive(buffer)
    }

    /// The words in the file: which tone, and for how long in seconds.
    private func words(in url: URL) throws -> [(tone: Int, seconds: Double)] {
        let data = try Data(contentsOf: url).dropFirst(44)
        var words: [(tone: Int, seconds: Double)] = []
        var start: Int?
        var last = 0
        var crossings = 0
        var above = false
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            func close() {
                guard let first = start else { return }
                let seconds = Double(last - first) / 16_000
                let frequency = Double(crossings) / seconds
                words.append((Int(((frequency - 300) / 50).rounded()), seconds))
                start = nil
                crossings = 0
            }
            for (index, sample) in samples.enumerated() {
                if abs(Int(sample)) > 1_000 {
                    if start == nil { start = index }
                    last = index
                    if (sample > 0) != above {
                        above = sample > 0
                        if above { crossings += 1 }
                    }
                } else if start != nil, index - last > 800 {
                    close()
                }
            }
            close()
        }
        return words
    }

    func testEveryWordOfFifteenMinutesIsRecordedOnce() throws {
        let recorder = Recorder()
        try recorder.expect(XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)))
        try recorder.begin(to: folder.appendingPathComponent("long.wav"))
        var live = 0
        recorder.onSound = { live += $0.count }
        let atStart = Self.footprint()
        // About a third each on the phone's microphone, wired and Bluetooth headsets.
        try speak(0 ..< 350, at: 48_000, into: recorder)
        let atFive = Self.footprint()
        try speak(350 ..< 700, at: 44_100, into: recorder)
        try speak(700 ..< 1050, at: 24_000, into: recorder)
        let atEnd = Self.footprint()
        let recording = try XCTUnwrap(recorder.finish())

        print("MEMORY start \(atStart) MB, a third in \(atFive) MB, end \(atEnd) MB; \(recording.durationMs) ms")
        XCTAssertGreaterThan(recording.durationMs, 900_000)
        XCTAssertEqual(live, Int(recording.durationMs) * 16, accuracy: 16, "the live words hear the same sound")
        let heard = try words(in: recording.url)
        XCTAssertEqual(heard.map(\.tone), (0 ..< 1050).map(Self.tone(ofWord:)))
        let cut = heard.enumerated().filter { abs($0.element.seconds - 0.4) > 0.01 }
        XCTAssertTrue(cut.isEmpty, "cut or stretched words: \(cut.prefix(5))")
        XCTAssertLessThan(atEnd - atStart, 20, "memory grows with the recording")
    }

    /// Runs a sound file of your own through the recorder, to compare what a voice model hears in both:
    /// TEST_RUNNER_SOUND_IN and TEST_RUNNER_SOUND_OUT name the WAV files.
    func testASoundFileFromOutside() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let input = environment["SOUND_IN"], let output = environment["SOUND_OUT"] else {
            throw XCTSkip("no sound file given")
        }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: input))
        let recorder = Recorder()
        try recorder.expect(file.processingFormat)
        try recorder.begin(to: URL(fileURLWithPath: output))
        let piece = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
        while file.framePosition < file.length {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: piece))
            try file.read(into: buffer, frameCount: piece)
            recorder.receive(buffer)
        }
        _ = recorder.finish()
    }

    /// The memory iOS counts against the app, in MB.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }
}
