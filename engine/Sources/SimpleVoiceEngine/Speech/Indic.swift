// FilePath: engine/Sources/SimpleVoiceEngine/Speech/Indic.swift
// Indic (Hinglish): Bodhan AI's Indic-Transcribe-Flex (Canary-1B-v2 fine-tune) on Core ML,
// decoding Hindi with the romanized prompt so it writes Roman Hinglish itself, with no
// transliteration step. The decoder keeps its keys and values between tokens (DecoderKV, see
// IndicModels) and runs on the Neural Engine. Kept resident like the other local models, and
// warmed up while it loads.

import EngineCore
import FluidAudio
import Foundation

actor IndicEngine {
    private let store: ModelStore
    private let gate = SerialGate()
    private var loaded: IndicModels?
    private var loading: Task<IndicModels, any Error>?
    /// The files the engine loads, plus the licence and notice the Indic Open Model License
    /// requires to travel with the weights.
    static let requiredEntries = [
        "\(ModelNames.Canary.preprocessor).mlmodelc", "\(ModelNames.Canary.encoderInt4).mlmodelc",
        "\(IndicModels.decoderName).mlmodelc", ModelNames.Canary.vocabularyFile, "Indic_Open_Model_License.md",
        "NOTICE.md",
    ]

    init(store: ModelStore) {
        self.store = store
    }

    func preload() async throws {
        _ = try await models()
    }

    func unload() {
        loading?.cancel()
        loading = nil
        guard loaded != nil else { return }
        loaded = nil
        Log.info("unloaded \(ModelID.indicHinglish.rawValue)")
    }

    /// Romanised Hinglish, like Hinglish Whisper: no language is reported for it.
    func transcribe(samples: [Float]) async throws -> TranscriptResult {
        guard !samples.isEmpty else { return TranscriptResult(text: "", language: nil) }
        let models = try await models()
        let text = try await gate.run { try models.transcribe(samples) }
        return TranscriptResult(text: text, language: nil)
    }

    private func models() async throws -> IndicModels {
        if let loaded { return loaded }
        if let loading { return try await loading.value }
        guard let hub = HubModel.forModel(.indicHinglish) else {
            throw EngineError("\(ModelID.indicHinglish.rawValue) has no download source")
        }
        let directory = try store.readyDirectory(for: hub)
        let task = Task { try Self.load(from: directory) }
        loading = task
        do {
            let models = try await task.value
            // A delete during the load removes the pending task; the result is then dropped.
            if loading == task {
                loading = nil
                loaded = models
            }
            return models
        } catch {
            if loading == task {
                loading = nil
            }
            throw error
        }
    }

    private static func load(from directory: URL) throws -> IndicModels {
        let id = ModelID.indicHinglish.rawValue
        guard #available(macOS 15, iOS 18, *) else {
            throw EngineError("\(id) needs \(ModelStore.statefulSystem) or later")
        }
        Log.info("loading \(id) from \(directory.path)")
        let started = ContinuousClock.now
        // FluidAudio's tokenizer force-casts vocab.json, so a malformed pack is turned away here instead.
        let vocabulary = directory.appendingPathComponent(ModelNames.Canary.vocabularyFile)
        try IndicPack.validateVocabulary(try Data(contentsOf: vocabulary))
        let models = try IndicModels(directory: directory, prompt: IndicPack.hinglishPrompt)
        // Core ML prepares each part on its first prediction, so one pass over a second of silence
        // runs here and the first dictation does not pay for it.
        _ = try models.transcribe([Float](repeating: 0, count: CanaryConfig.sampleRate))
        Log.info("loaded \(id) in \(ContinuousClock.now - started)")
        return models
    }
}
