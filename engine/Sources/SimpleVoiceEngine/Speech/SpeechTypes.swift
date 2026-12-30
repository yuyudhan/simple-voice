// FilePath: engine/Sources/SimpleVoiceEngine/Speech/SpeechTypes.swift
// What the speech models and their callers share. The iPhone app compiles this folder too
// (apps/mobile/plugins/sv-native/ios), so nothing in it may need macOS or the helper's protocol.

import Foundation

/// An error whose message is sent to the app verbatim.
struct EngineError: LocalizedError, CustomStringConvertible {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
    var description: String { message }
}

/// Turns any thrown error into the single-line message the app shows to the user.
func describe(_ error: any Error) -> String {
    if let engineError = error as? EngineError {
        return engineError.message
    }
    if let localized = error as? any LocalizedError, let text = localized.errorDescription, !text.isEmpty {
        return text
    }
    // Cocoa errors (URL loading, file system, Core Audio) carry their own readable description;
    // plain Swift errors do not, and their case name is more useful than the generic bridge text.
    let bridged = error as NSError
    if let text = bridged.userInfo[NSLocalizedDescriptionKey] as? String, !text.isEmpty {
        return text
    }
    // Errors from system frameworks without a message (a refused connection surfaces as a bare
    // NSPOSIXErrorDomain error) still have a readable generated description.
    let systemDomains = [NSPOSIXErrorDomain, NSURLErrorDomain, NSCocoaErrorDomain, NSOSStatusErrorDomain]
    if systemDomains.contains(bridged.domain) {
        return bridged.localizedDescription
    }
    return String(describing: error)
}

enum Log {
    static func info(_ message: String) {
        write("info", message)
    }

    static func error(_ message: String) {
        write("error", message)
    }

    private static func write(_ level: String, _ message: String) {
        let line = "simple-voice-engine [\(level)] \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

enum ModelID: String, Sendable, CaseIterable {
    case parakeetTdtV3 = "parakeet-tdt-v3"
    case parakeetTdtV2 = "parakeet-tdt-v2"
    case parakeetFlash = "parakeet-flash"
    /// FluidVoice's Fluid Speech Pico (Parakeet TDT v3, compressed; CC-BY-4.0).
    case fluidSpeechPico = "fluid-speech-pico"
    case whisperLargeV3Turbo = "whisper-large-v3-turbo"
    case whisperHinglish = "whisper-hinglish"
    /// Indic (Hinglish): Bodhan AI / AI4Bharat's Indic-Transcribe-Flex (Canary-1B-v2 fine-tune,
    /// Indic Open Model License v1.0) writing Hindi in Roman letters.
    case indicHinglish = "indic-hinglish"
    /// TinyASR (Telegram, Apache-2.0): small CPU models, one per language group.
    case tinyAsr = "tinyasr"
    case appleSpeech = "apple-speech"
    case appleIntelligence = "apple-intelligence"
    /// Local text generation (llama.cpp, Qwen3 4B Instruct 2507, Apache-2.0).
    case qwen3Instruct = "qwen3-4b-instruct"
    /// Speaker diarization (FluidAudio offline pipeline, pyannote Community-1, CC-BY-4.0).
    case speakerDiarization = "speaker-diarization"
    /// Translation (llama.cpp T5 encoder-decoder, Google MADLAD-400 3B MT, Apache-2.0).
    case madlad = "madlad400-3b-mt"
    /// Personal dictionary boosting for Parakeet TDT (FluidAudio CTC keyword spotter, Parakeet
    /// CTC 110M, CC-BY-4.0).
    case parakeetVocabulary = "parakeet-vocabulary"

    /// Models that recognise audio incrementally while it is recorded (`stream_start`).
    var streams: Bool {
        switch self {
        case .parakeetTdtV3, .parakeetTdtV2, .parakeetFlash, .fluidSpeechPico, .appleSpeech:
            true
        case .whisperLargeV3Turbo, .whisperHinglish, .indicHinglish, .tinyAsr, .appleIntelligence, .qwen3Instruct,
            .speakerDiarization, .madlad, .parakeetVocabulary:
            false
        }
    }

    static func parse(_ raw: String) throws -> ModelID {
        guard let id = ModelID(rawValue: raw) else {
            throw EngineError("unknown model `\(raw)`")
        }
        return id
    }
}

enum LanguageCode {
    /// The lowercased primary subtag of a language code or locale (`en-GB` → `en`), or nil when
    /// the app did not send one.
    static func primary(_ language: String?) -> String? {
        guard let language else { return nil }
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.split(whereSeparator: { $0 == "-" || $0 == "_" }).first else { return nil }
        return first.lowercased()
    }
}

enum ModelAvailability: String, Encodable, Sendable {
    case ready
    case notDownloaded = "not_downloaded"
    case unsupported
}

struct ModelStatusResult: Encodable, Sendable {
    let status: ModelAvailability
    /// Bytes on disk when ready; the download size when not downloaded and the size is known.
    var sizeBytes: Int64?
    let reason: String?
    /// Whether `stream_start` accepts this model.
    var streaming = false
    /// Prompt plus output token budget of a language model.
    var contextTokens: Int?
    /// Licence and origin of a downloadable model, shown before the user downloads it.
    var license: String?
    var source: String?
    var revision: String?

    static func ready(sizeBytes: Int64? = nil) -> ModelStatusResult {
        ModelStatusResult(status: .ready, sizeBytes: sizeBytes, reason: nil)
    }

    static func notDownloaded(reason: String? = nil) -> ModelStatusResult {
        ModelStatusResult(status: .notDownloaded, sizeBytes: nil, reason: reason)
    }

    static func unsupported(_ reason: String) -> ModelStatusResult {
        ModelStatusResult(status: .unsupported, sizeBytes: nil, reason: reason)
    }
}

struct TranscriptResult: Encodable, Sendable {
    let text: String
    let language: String?
    var quality: TranscriptQuality? = nil
    /// Present when the request asked for `timestamps`.
    var segments: [TimedSegment]? = nil
    /// Dictionary terms the audio-backed rescorer wrote in (Parakeet TDT with `vocabulary`).
    var dictionaryFixes: Int? = nil
}

/// A stretch of transcript and where it sits in the audio, in milliseconds from the start.
struct TimedSegment: Encodable, Sendable, Equatable {
    let startMs: Int64
    let endMs: Int64
    let text: String
}

/// How sure the model was of a transcript; which fields are present depends on the model family.
struct TranscriptQuality: Encodable, Sendable {
    var avgLogprob: Float? = nil
    var compressionRatio: Float? = nil
    var noSpeechProb: Float? = nil
    var confidence: Float? = nil
}

/// Progress events for one request, rate limited to at most 10 per second. Fractions never go
/// backwards, so late-arriving reports from concurrent callbacks are dropped.
actor ProgressSink {
    private let send: @Sendable (Double, String) async -> Void
    private var lastEmit: ContinuousClock.Instant?
    private var lastFraction = -1.0

    init(send: @escaping @Sendable (Double, String) async -> Void) {
        self.send = send
    }

    func report(_ fraction: Double, _ message: String, force: Bool = false) async {
        guard fraction >= lastFraction else { return }
        let now = ContinuousClock.now
        if !force, let lastEmit, now - lastEmit < .milliseconds(100) {
            return
        }
        lastEmit = now
        lastFraction = fraction
        await send(fraction, message)
    }
}
