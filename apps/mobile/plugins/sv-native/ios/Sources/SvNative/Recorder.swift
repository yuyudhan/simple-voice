// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/Recorder.swift
// The session's microphone. iOS lets an app keep recording in the background only if it
// started in the foreground, so the engine starts with the session and runs until it ends;
// a dictation just switches writing on and off. Audio arrives on the engine's thread and is
// written as 16 kHz mono PCM16 WAV, the format Groq Whisper and the desktop app use.

import AVFoundation
import Foundation
import SvShared

enum RecorderError: LocalizedError {
    case format
    case serviceDown
    case file(String)

    var errorDescription: String? {
        switch self {
        case .format: return "The microphone's audio format is not supported"
        case .serviceDown: return "The iPhone's audio is restarting"
        case .file(let reason): return "Could not save the recording: \(reason)"
        }
    }
}

final class Recorder: SessionMicrophone {
    private var engine = AVAudioEngine()
    private let lock = NSLock()
    private var writer: WavWriter?
    private var converter: AVAudioConverter?
    /// Also gets the recording's 16 kHz sound, on the engine's thread.
    var onSound: ((UnsafeBufferPointer<Int16>) -> Void)?
    private var slicer = LevelSlicer()
    private var started = false
    private var serviceIsDown = false

    /// False too when iOS stopped the engine by itself.
    var running: Bool { started && engine.isRunning }

    /// The voice levels since `begin`.
    var levels: VoiceLevels {
        lock.lock()
        defer { lock.unlock() }
        return slicer.levels
    }

    var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return writer != nil
    }

    /// The recording cannot grow any more: the phone's storage is full.
    var isFull: Bool {
        lock.lock()
        defer { lock.unlock() }
        return writer?.isFull == true
    }

    /// Starts the audio session and a new engine; a recording continues. iOS allows a first start only
    /// while the app is open.
    func start() throws {
        if serviceIsDown { throw RecorderError.serviceDown }
        dropEngine()
        let audio = AVAudioSession.sharedInstance()
        // Mixing keeps music playing. Without the hands-free profile, headphones keep their music
        // quality while the session waits; the phone is in the user's hand, so its own microphone hears.
        try audio.setCategory(
            .playAndRecord, mode: .default,
            options: [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker])
        // iOS stops the whole phone's haptics while an app has the microphone, which here is the whole
        // time the session waits, so the keyboard could not be felt (MB-20). A session without them
        // still records.
        try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try audio.setActive(true)
        try startEngine()
    }

    /// iOS's audio service stopped. Until it is back a call to it can hang and then end the app, also
    /// one through the old engine, so that engine is let go without being called.
    func serviceLost() {
        serviceIsDown = true
        started = false
    }

    func serviceReturned() {
        started = false
        serviceIsDown = false
    }

    private func dropEngine() {
        guard started else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        started = false
    }

    private func startEngine() throws {
        // A new engine reads the microphone in use now. One kept from an earlier session can hold the
        // format of a headset since unplugged, and installTap raises on the mismatch.
        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        try expect(format)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.receive(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            // A second tap on the same bus raises, so the next session needs this one gone.
            input.removeTap(onBus: 0)
            throw error
        }
        started = true
    }

    /// Gets ready for sound in `format`; a recording goes on through a change of microphone.
    func expect(_ format: AVAudioFormat) throws {
        // Without a usable microphone the format is empty, and installTap raises on it.
        guard format.sampleRate > 0, format.channelCount > 0,
            let target = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: target)
        else { throw RecorderError.format }
        self.converter = converter
    }

    /// Stops the engine and gives the microphone back.
    func stop() {
        _ = finish()
        guard started else { return }
        dropEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func begin(to url: URL) throws {
        let next = try WavWriter(url: url)
        lock.lock()
        writer = next
        slicer = LevelSlicer()
        lock.unlock()
    }

    /// Ends the current recording: its file and length in milliseconds, or nil if none.
    func finish() -> (url: URL, durationMs: Int64)? {
        lock.lock()
        let current = writer
        writer = nil
        lock.unlock()
        guard let current else { return nil }
        current.close()
        return (current.url, current.durationMs)
    }

    /// Ends the current recording and deletes it.
    func discard() {
        if let file = finish() {
            try? FileManager.default.removeItem(at: file.url)
        }
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let current = writer
        if current != nil, let channel = buffer.floatChannelData?[0] {
            let sound = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            slicer.add(sound, sampleRate: buffer.format.sampleRate)
        }
        lock.unlock()
        guard let current, let converter else { return }
        let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity)
        else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let sound = out.int16ChannelData?[0] else { return }
        current.append(out)
        onSound?(UnsafeBufferPointer(start: sound, count: Int(out.frameLength)))
    }
}

/// A WAV file whose header is written once its length is known. The audio thread appends while
/// the main thread closes, so both take the lock, and samples that arrive after `close` are dropped.
final class WavWriter {
    let url: URL
    private let handle: FileHandle
    private let lock = NSLock()
    private var samples: Int64 = 0
    private var closed = false
    private var failed = false
    private static let headerBytes = 44
    private static let sampleRate: Int64 = 16_000

    init(url: URL) throws {
        self.url = url
        let manager = FileManager.default
        try? manager.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard manager.createFile(atPath: url.path, contents: Data(count: Self.headerBytes)) else {
            throw RecorderError.file(url.lastPathComponent)
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    /// Writing failed before `close`.
    var isFull: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failed
    }

    var durationMs: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return samples * 1000 / Self.sampleRate
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.int16ChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        do {
            // Not `write(_:)`, which raises instead of throwing when the disk is full.
            try handle.write(contentsOf: Data(bytes: data, count: count * 2))
            samples += Int64(count)
        } catch {
            closed = true
            failed = true
        }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        try? handle.seek(toOffset: 0)
        try? handle.write(contentsOf: header())
        try? handle.close()
    }

    private func header() -> Data {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func int32(_ value: Int64) {
            withUnsafeBytes(of: UInt32(truncatingIfNeeded: value).littleEndian) {
                data.append(contentsOf: $0)
            }
        }
        func int16(_ value: UInt16) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let dataBytes = samples * 2
        text("RIFF")
        int32(36 + dataBytes)
        text("WAVE")
        text("fmt ")
        int32(16)
        int16(1)  // PCM
        int16(1)  // mono
        int32(Self.sampleRate)
        int32(Self.sampleRate * 2)  // byte rate
        int16(2)  // block align
        int16(16)  // bits per sample
        text("data")
        int32(dataBytes)
        return data
    }
}

extension Recorder {
    static let takenMessage = "A call or another app is using the microphone"

    /// Whether `error` says that iOS keeps the microphone for a call or another app.
    static func isTaken(_ error: Error) -> Bool {
        let code = (error as NSError).code
        return code == AVAudioSession.ErrorCode.insufficientPriority.rawValue
            || code == AVAudioSession.ErrorCode.isBusy.rawValue
    }

    /// Where recordings wait until they are written down.
    static var directory: URL {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)
        let base = support.first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("audio", isDirectory: true)
    }
}
