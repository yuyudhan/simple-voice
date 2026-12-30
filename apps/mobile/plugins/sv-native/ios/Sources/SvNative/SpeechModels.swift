// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/SpeechModels.swift
// The speech models this phone runs, as Rust asks for them (src/speech.rs): their state, their
// download and deletion, and transcribing a recording.

import Foundation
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
    /// Apple Speech's own download, started without being asked; one at a time.
    private var fetching: Task<Void, Never>?

    /// The models of `args` that can transcribe now. Online, it also starts installing Apple
    /// Speech when Rust wants it; `installed` runs once that finished.
    func ready(_ args: ReachArgs, online: Bool, installed: @escaping @Sendable () -> Void) async -> [String] {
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

    func status(_ model: String, language: String?) async -> SpeechModelStatus {
        guard model == AppleSpeech.id else {
            return SpeechModelStatus(status: .unsupported, reason: SpeechError.unknownModel(model).errorDescription)
        }
        return await AppleSpeech.status(language: language)
    }

    func download(_ args: DownloadArgs) async throws {
        guard args.model == AppleSpeech.id else { throw SpeechError.unknownModel(args.model) }
        let channel = args.progress
        try await AppleSpeech.download(language: args.language) { fraction in
            // A lost progress report only leaves the bar where it was.
            try? channel.send(DownloadProgress(fraction: fraction))
        }
    }

    /// iOS keeps Apple Speech's files and frees them itself: nothing of ours to delete.
    func delete(_ model: String) throws {
        throw SpeechError.unknownModel(model)
    }

    func transcribe(_ args: TranscribeArgs) async throws -> Transcript {
        guard args.model == AppleSpeech.id else { throw SpeechError.unknownModel(args.model) }
        return try await AppleSpeech.transcribe(URL(fileURLWithPath: args.wavPath), language: args.language)
    }
}
