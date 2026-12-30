// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SpeechEngine/PhoneModels.swift
// The desktop engine's downloadable speech models (Speech/, a link to its folder) on the phone.
// One is in memory at a time: it stays through a session and goes on a memory warning, when the
// session ends or when another one is used.

import Foundation

public actor PhoneModels {
    public struct Status: Sendable {
        public enum Availability: Sendable { case ready, notDownloaded, unsupported }

        public let availability: Availability
        /// On the phone when ready, else to download.
        public let sizeBytes: Int64?
        public let reason: String?
        public let license: String?
        public let source: String?
    }

    public struct Recording: Sendable {
        let path: String
        let language: String?
        let languages: [String]
        let vocabulary: [String]

        /// `language` pins one; `languages` are those a model that detects may choose from.
        public init(path: String, language: String?, languages: [String], vocabulary: [String]) {
            self.path = path
            self.language = language
            self.languages = languages
            self.vocabulary = vocabulary
        }
    }

    private static let offered: [ModelID] = [.fluidSpeechPico, .tinyAsr, .indicHinglish, .parakeetTdtV3]

    private let store: ModelStore
    private let parakeet: ParakeetEngine
    private let tinyAsr: TinyAsrEngine
    private let indic: IndicEngine
    private var resident: ModelID?
    /// Loads and transcriptions under way; the model is only freed between them.
    private var uses = 0
    private var releaseWanted = false

    public init(directory: URL) {
        store = ModelStore(root: directory)
        parakeet = ParakeetEngine(store: store)
        tinyAsr = TinyAsrEngine(store: store)
        indic = IndicEngine(store: store)
    }

    /// Nil for a model that is not one of these.
    public nonisolated func status(_ model: String) -> Status? {
        guard let (_, hub) = try? Self.find(model) else { return nil }
        let status = store.status(of: hub)
        let availability: Status.Availability =
            switch status.status {
            case .ready: .ready
            case .notDownloaded: .notDownloaded
            case .unsupported: .unsupported
            }
        return Status(
            availability: availability, sizeBytes: status.sizeBytes, reason: status.reason,
            license: status.license, source: status.source)
    }

    /// `progress` gets fractions of 1.
    public func download(_ model: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        let (id, hub) = try Self.find(model)
        if let reason = ModelStore.unsupported(id) { throw EngineError(reason) }
        // Models can be downloaded again, so they stay out of the phone's iCloud backup.
        var root = store.root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        try await store.download(hub, progress: ProgressSink { fraction, _ in progress(fraction) })
    }

    public func delete(_ model: String) async throws {
        let (id, hub) = try Self.find(model)
        if resident == id { await free() }
        try await store.delete(hub)
    }

    /// Loads the model, so the first dictation does not wait for it.
    public func prepare(_ model: String) async throws {
        let (id, _) = try Self.find(model)
        try await use(id) {
            switch id {
            case .tinyAsr: try await self.tinyAsr.preload()
            case .indicHinglish: try await self.indic.preload()
            default: try await self.parakeet.preload(id)
            }
        }
    }

    public func transcribe(_ model: String, _ recording: Recording) async throws -> (text: String, language: String?) {
        let (id, _) = try Self.find(model)
        let result = try await use(id) { () -> TranscriptResult in
            let samples = try AudioLoader.loadSamples(path: recording.path)
            switch id {
            case .tinyAsr:
                let request = TinyAsrRequest(
                    language: recording.language, languages: recording.languages,
                    vocabulary: recording.vocabulary, timestamps: false)
                return try await self.tinyAsr.transcribe(samples, request: request)
            case .indicHinglish:
                return try await self.indic.transcribe(samples: samples)
            default:
                return try await self.parakeet.transcribe(
                    id, samples: samples, language: recording.language, timestamps: false)
            }
        }
        return (result.text, result.language)
    }

    /// The words of a recording as it goes on; nil for a model that only hears finished recordings.
    public nonisolated func live(_ model: String, language: String?) -> LiveWords? {
        guard let (id, _) = try? Self.find(model), id.streams else { return nil }
        return LiveWords { [parakeet] in
            let (models, version) = try await parakeet.tdtModels(id)
            return try await SlidingWindowLive.start(models: models, version: version, language: language)
        }
    }

    /// Frees the model's memory, once a transcription under way has its text.
    public func release() async {
        if uses > 0 {
            releaseWanted = true
        } else {
            await free()
        }
    }

    private func use<T: Sendable>(_ id: ModelID, _ work: () async throws -> T) async throws -> T {
        uses += 1
        releaseWanted = false
        if let resident, resident != id { await free() }
        resident = id
        let result: Result<T, any Error>
        do {
            result = .success(try await work())
        } catch {
            result = .failure(error)
        }
        uses -= 1
        if releaseWanted, uses == 0 {
            releaseWanted = false
            await free()
        }
        return try result.get()
    }

    private func free() async {
        guard let id = resident else { return }
        resident = nil
        switch id {
        case .tinyAsr: await tinyAsr.unload()
        case .indicHinglish: await indic.unload()
        default: await parakeet.unload(id)
        }
    }

    private static func find(_ model: String) throws -> (ModelID, HubModel) {
        let id = try ModelID.parse(model)
        guard offered.contains(id), let hub = HubModel.forModel(id) else {
            throw EngineError("\(model) does not run on this iPhone")
        }
        return (id, hub)
    }
}
