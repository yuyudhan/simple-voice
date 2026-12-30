// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/SpeechModels.swift
// The speech models this phone runs, as Rust asks for them (src/speech.rs): their state, their
// download and deletion, and transcribing a recording.

import Foundation
import SpeechEngine
import Tauri

/// One model's state, in the desktop engine's words.
struct SpeechModelStatus: Codable {
    enum Availability: String, Codable {
        case ready, unsupported
        case notDownloaded = "not_downloaded"
    }

    var status: Availability
    var sizeBytes: Int64?
    var reason: String?
    var license: String?
    var source: String?
}

struct Transcript: Codable {
    let text: String
    let language: String?
}

struct ModelArgs: Decodable {
    let model: String
    let language: String?
}

struct ReachArgs: Decodable {
    let models: [ModelArgs]
    /// The voice the settings name; it may be one that does not run here (Groq).
    let chosen: String
    let fetchAppleSpeech: Bool
}

struct DownloadArgs: Decodable {
    let model: String
    let language: String?
    let progress: Channel
}

struct TranscribeArgs: Decodable {
    let model: String
    let wavPath: String
    let language: String?
    let languages: [String]
    let vocabulary: [String]
}

struct SpeechReach: Encodable {
    let online: Bool
    let offersModels: Bool
    let readyModels: [String]
}

private struct DownloadProgress: Encodable {
    let fraction: Double
}

actor SpeechModels {
    private let models = PhoneModels(directory: SpeechModels.directory)
    private var chosen: String?
    /// The one language each model is told, by model id.
    private var languages: [String: String] = [:]
    /// Apple Speech's own download, started without being asked; one at a time.
    private var fetching: Task<Void, Never>?

    /// The models of `args` that can transcribe now. Online, it also starts installing Apple
    /// Speech when Rust wants it; `installed` runs once that finished.
    func ready(_ args: ReachArgs, online: Bool, installed: @escaping @Sendable () -> Void) async -> [String] {
        chosen = args.chosen
        languages = args.models.reduce(into: [:]) { $0[$1.model] = $1.language }
        var ready: [String] = []
        for model in args.models {
            let status = await status(model.model, language: model.language).status
            if status == .ready { ready.append(model.model) }
            guard model.model == AppleSpeech.id, status == .notDownloaded else { continue }
            if online, args.fetchAppleSpeech, fetching == nil {
                fetching = Task { await fetchAppleSpeech(model.language, installed: installed) }
            }
        }
        return ready
    }

    private func fetchAppleSpeech(_ language: String?, installed: @Sendable () -> Void) async {
        let done: Void? = try? await AppleSpeech.download(language: language) { _ in }
        fetching = nil
        if done != nil { installed() }
    }

    /// Shows what is said while it is said; nil for a voice that only hears finished recordings.
    func live(_ model: String) -> LiveWords? {
        let language = languages[model]
        return model == AppleSpeech.id
            ? AppleSpeech.live(language: language) : models.live(model, language: language)
    }

    /// Loads the chosen model, so a session's first dictation does not wait for it.
    func prepare() async {
        guard let chosen, models.status(chosen)?.availability == .ready else { return }
        do {
            try await models.prepare(chosen)
        } catch {
            // The dictation that needs the model reports the same failure to the user.
            NSLog("%@ did not load: %@", chosen, error.localizedDescription)
        }
    }

    /// Frees the loaded model's memory; the next use loads it again.
    func release() async {
        await models.release()
    }

    func status(_ model: String, language: String?) async -> SpeechModelStatus {
        if model == AppleSpeech.id { return await AppleSpeech.status(language: language) }
        guard let found = models.status(model) else {
            return SpeechModelStatus(status: .unsupported, reason: SpeechError.unknownModel(model).errorDescription)
        }
        let status: SpeechModelStatus.Availability =
            switch found.availability {
            case .ready: .ready
            case .notDownloaded: .notDownloaded
            case .unsupported: .unsupported
            }
        return SpeechModelStatus(
            status: status, sizeBytes: found.sizeBytes, reason: found.reason, license: found.license,
            source: found.source)
    }

    func download(_ args: DownloadArgs) async throws {
        let channel = args.progress
        let report: @Sendable (Double) -> Void = { fraction in
            // A lost progress report only leaves the bar where it was.
            try? channel.send(DownloadProgress(fraction: fraction))
        }
        if args.model == AppleSpeech.id {
            try await AppleSpeech.download(language: args.language, progress: report)
        } else {
            try await models.download(args.model, progress: report)
        }
    }

    /// iOS keeps Apple Speech's files and frees them itself: nothing of ours to delete.
    func delete(_ model: String) async throws {
        guard model != AppleSpeech.id else { throw SpeechError.unknownModel(model) }
        try await models.delete(model)
    }

    func transcribe(_ args: TranscribeArgs) async throws -> Transcript {
        if args.model == AppleSpeech.id {
            return try await AppleSpeech.transcribe(URL(fileURLWithPath: args.wavPath), language: args.language)
        }
        let recording = PhoneModels.Recording(
            path: args.wavPath, language: args.language, languages: args.languages, vocabulary: args.vocabulary)
        let heard = try await models.transcribe(args.model, recording)
        return Transcript(text: heard.text, language: heard.language)
    }

    private static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        let base = support.first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("models", isDirectory: true)
    }
}
