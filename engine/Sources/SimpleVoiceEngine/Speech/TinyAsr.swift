// FilePath: engine/Sources/SimpleVoiceEngine/Speech/TinyAsr.swift
// TinyASR (https://github.com/dkaraush/tinyasr, Apache-2.0): int4 Zipformer models of about
// 30 MB each that run on the CPU, linked from engine/tinyasr. A model hears exactly one
// language per recording, so the bundled tinylid picks it first when several are allowed.

import CTinyASR
import EngineCore
import Foundation

/// What one TinyASR transcription is asked to do.
struct TinyAsrRequest: Sendable {
    /// Pins recognition to one language; skips detection.
    let language: String?
    /// Languages detection may choose from; empty means every language of the packs.
    let languages: [String]
    /// Personal dictionary names decoding leans towards.
    let vocabulary: [String]
    let timestamps: Bool
}

/// The loaded packs, kept in memory so a dictation only pays for inference. Transcriptions run
/// one at a time: each already uses every performance core.
actor TinyAsrEngine {
    private let store: ModelStore
    private let gate = SerialGate()
    private var loaded: TinyAsrRuntime?
    private var loading: Task<TinyAsrRuntime, any Error>?

    init(store: ModelStore) {
        self.store = store
    }

    func preload() async throws {
        _ = try await runtime()
    }

    func unload() {
        loading?.cancel()
        loading = nil
        guard loaded != nil else { return }
        // A running transcription holds its own reference; the memory is freed when it ends.
        loaded = nil
        Log.info("unloaded \(ModelID.tinyAsr.rawValue)")
    }

    func transcribe(_ samples: [Float], request: TinyAsrRequest) async throws -> TranscriptResult {
        // Before loading, so an unsupported language fails at once and says so.
        let candidates = try TinyAsrPack.candidates(
            pinned: LanguageCode.primary(request.language),
            allowed: request.languages.compactMap { LanguageCode.primary($0) }
        )
        let runtime = try await runtime()
        return try await gate.run {
            guard let language = runtime.spokenLanguage(in: samples, among: candidates) else {
                return TranscriptResult(text: "", language: nil, segments: request.timestamps ? [] : nil)
            }
            let hear = { (samples: [Float]) in
                var words: [TinyAsrPack.Word] = []
                for lead in TinyAsrPack.leads where words.isEmpty {
                    words = try runtime.words(
                        in: samples, after: lead, language: language, vocabulary: request.vocabulary)
                }
                return words
            }
            var words = try hear(samples)
            if !words.isEmpty {
                for gap in SpeechGaps.find(in: samples, words: words) {
                    words = SpeechGaps.fill(words, gap: gap, with: try hear(Array(samples[gap])))
                }
            }
            return TranscriptResult(
                text: words.map(\.text).joined(separator: " "),
                language: language,
                segments: request.timestamps
                    ? Timeline.segments(from: words.map { TimedWord(text: $0.text, start: $0.start, end: $0.end) })
                    : nil
            )
        }
    }

    private func runtime() async throws -> TinyAsrRuntime {
        if let loaded { return loaded }
        if let loading { return try await loading.value }
        guard let hub = HubModel.forModel(.tinyAsr) else {
            throw EngineError("\(ModelID.tinyAsr.rawValue) has no download source")
        }
        let directory = try store.readyDirectory(for: hub)
        let task = Task { try TinyAsrRuntime(directory: directory) }
        loading = task
        do {
            let runtime = try await task.value
            // A delete during the load removes the pending task; the result is then dropped.
            if loading == task {
                loading = nil
                loaded = runtime
            }
            return runtime
        } catch {
            if loading == task {
                loading = nil
            }
            throw error
        }
    }
}

/// TinyASR's native models. They are read-only once loaded, and the native memory is freed with
/// the last reference.
private final class TinyAsrRuntime: @unchecked Sendable {
    /// Audio handed over between cancellation checks: 20 s.
    private static let chunkSamples = 20 * Int(AudioLoader.sampleRate)
    /// Longest reason TinyASR writes for a failure.
    private static let reasonBytes = 512

    private var packs: [String: OpaquePointer] = [:]
    private var detector: OpaquePointer?

    init(directory: URL) throws {
        let id = ModelID.tinyAsr.rawValue
        Log.info("loading \(id) from \(directory.path)")
        let started = ContinuousClock.now
        let threads = Self.performanceCores()
        let speechDetector = try Self.read(TinyAsrPack.speechDetector, in: directory)
        for pack in TinyAsrPack.all {
            let model = try Self.load(pack, speechDetector: speechDetector, from: directory)
            tinyasr_set_threads(model, threads)
            packs[pack.file] = model
        }
        let languages = try Self.read(TinyAsrPack.languageDetector, in: directory)
        detector = languages.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        let hearsSpeech = speechDetector.withUnsafeBytes {
            tinylid_set_vad(detector, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) == 0
        }
        guard detector != nil, hearsSpeech else {
            throw Self.damaged(TinyAsrPack.languageDetector, "not a language detector")
        }
        tinylid_set_threads(detector, threads)
        Log.info("loaded \(id) in \(ContinuousClock.now - started)")
    }

    deinit {
        for model in packs.values {
            tinyasr_free(model)
        }
        tinylid_free(detector)
    }

    /// The likeliest of `candidates`, or nil when several are possible and nobody speaks.
    func spokenLanguage(in samples: [Float], among candidates: [String]) -> String? {
        if candidates.count == 1 { return candidates[0] }
        var code = [CChar](repeating: 0, count: 32)
        let found = tinylid_detect(
            detector, samples, samples.count, candidates.joined(separator: ","), &code, code.count, nil)
        guard found == 1 else { return nil }
        return code.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } }
    }

    /// The words heard when `lead` seconds of silence come before the recording, timed from the
    /// start of the recording itself.
    func words(
        in samples: [Float], after lead: TimeInterval, language: String, vocabulary: [String]
    ) throws -> [TinyAsrPack.Word] {
        guard let model = TinyAsrPack.hearing(language).flatMap({ packs[$0.file] }) else {
            throw EngineError("\(ModelID.tinyAsr.rawValue) has no pack for \(language)")
        }
        var reason = [CChar](repeating: 0, count: Self.reasonBytes)
        // Beam width 0 is TinyASR's own default.
        guard let recording = tinyasr_file_new(model, language, 0, &reason, reason.count) else {
            throw EngineError("\(ModelID.tinyAsr.rawValue): \(Self.text(reason))")
        }
        defer { tinyasr_file_free(recording) }
        if !vocabulary.isEmpty {
            // As a chat title, the source TinyASR trusts most; score 0 is its default strength.
            tinyasr_file_set_context(recording, TinyAsrPack.context(from: vocabulary), nil, nil, 0)
        }
        var words: [TinyAsrPack.Word] = []
        func drain() throws {
            while let reply = tinyasr_file_next(recording) {
                words += try TinyAsrPack.words(fromJSON: String(cString: reply))
                try Task.checkCancellation()
            }
        }
        let silence = [Float](repeating: 0, count: Int(lead * AudioLoader.sampleRate))
        tinyasr_file_push(recording, silence, silence.count)
        try samples.withUnsafeBufferPointer { audio in
            for start in stride(from: 0, to: audio.count, by: Self.chunkSamples) {
                let chunk = audio[start..<min(start + Self.chunkSamples, audio.count)]
                tinyasr_file_push(recording, UnsafeBufferPointer(rebasing: chunk).baseAddress, chunk.count)
                try drain()
                try Task.checkCancellation()
            }
        }
        tinyasr_file_finish(recording)
        try drain()
        return words.map { $0.earlier(by: lead) }
    }

    private static func load(_ pack: TinyAsrPack, speechDetector: Data, from directory: URL) throws -> OpaquePointer {
        let recognizer = try read(pack.file, in: directory)
        var reason = [CChar](repeating: 0, count: reasonBytes)
        let model = recognizer.withUnsafeBytes { asr in
            speechDetector.withUnsafeBytes { vad in
                tinyasr_load(
                    asr.bindMemory(to: UInt8.self).baseAddress, asr.count,
                    vad.bindMemory(to: UInt8.self).baseAddress, vad.count,
                    &reason, reason.count)
            }
        }
        guard let model else { throw damaged(pack.file, text(reason)) }
        return model
    }

    private static func read(_ file: String, in directory: URL) throws -> Data {
        let url = directory.appendingPathComponent(file)
        do {
            // Again after the download: with a damaged model TinyASR loads and hears nothing.
            guard try ModelArchive.sha256Hex(of: url) == TinyAsrPack.checksums[file] else {
                throw EngineError("the file is damaged")
            }
            return try Gzip.unpack(Data(contentsOf: url))
        } catch {
            throw damaged(file, describe(error))
        }
    }

    private static func damaged(_ file: String, _ reason: String) -> EngineError {
        EngineError("\(ModelID.tinyAsr.rawValue) could not load \(file) (\(reason)); delete it and download it again")
    }

    private static func text(_ reason: [CChar]) -> String {
        reason.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } ?? "" }
    }

    /// TinyASR's steps wait for their slowest thread, so efficiency cores only hold it up.
    private static func performanceCores() -> UInt32 {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0, cores > 0 else { return 1 }
        return UInt32(cores)
    }
}
