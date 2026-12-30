// FilePath: engine/Sources/SimpleVoiceEngine/Speech/IndicModels.swift
// Indic-Transcribe-Flex on Core ML: the published Preprocessor (CPU) and EncoderInt4, and
// DecoderKV, the decoder with its attention keys and values kept in Core ML states so each token is
// one small step that runs on the Neural Engine. DecoderKV's `fill` function writes the encoder's
// keys and values for a window, `prompt` runs the whole prompt at once, `step` runs one token; all
// three use the same MLState.

import CoreML
import EngineCore
import FluidAudio
import Foundation

/// Needs macOS 15 or iOS 18 (Core ML states and multifunction models); `init` throws on older systems.
final class IndicModels: @unchecked Sendable {
    static let decoderName = "DecoderKV"

    private let preprocessor: MLModel
    private let encoder: MLModel
    private let fill: MLModel
    private let promptModel: MLModel
    private let step: MLModel
    private let tokenizer: Tokenizer
    private let prompt: [Int32]
    /// Pieces that begin a word (SentencePiece's `▁` prefix), where a repetition loop is cut.
    private let wordStarts: Set<Int32>

    /// Loads the models in `directory`; nothing is compiled at run time (the pack ships .mlmodelc).
    init(directory: URL, prompt: [Int32]) throws {
        guard #available(macOS 15, iOS 18, *) else {
            throw EngineError("\(Self.decoderName) needs \(ModelStore.statefulSystem) or later")
        }
        func model(_ name: String, _ part: IndicPack.Part, function: String? = nil) throws -> MLModel {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = IndicPack.computeUnits(for: part)
            configuration.functionName = function
            return try MLModel(
                contentsOf: directory.appendingPathComponent("\(name).mlmodelc"), configuration: configuration)
        }
        preprocessor = try model(ModelNames.Canary.preprocessor, .preprocessor)
        encoder = try model(ModelNames.Canary.encoderInt4, .encoder)
        fill = try model(Self.decoderName, .decoder, function: "fill")
        promptModel = try model(Self.decoderName, .decoder, function: "prompt")
        step = try model(Self.decoderName, .decoder, function: "step")
        tokenizer = try Tokenizer(vocabPath: directory.appendingPathComponent(ModelNames.Canary.vocabularyFile))
        wordStarts = Set(tokenizer.vocabulary.compactMap { $0.value.hasPrefix("\u{2581}") ? Int32($0.key) : nil })
        self.prompt = prompt
    }

    /// Transcript of 16 kHz mono samples; audio over 15 s is decoded in overlapping windows. A
    /// window whose decode loops is decoded again in two halves (`IndicDecoding.retryWindows`).
    func transcribe(_ samples: [Float]) throws -> String {
        guard #available(macOS 15, iOS 18, *) else {
            throw EngineError("\(Self.decoderName) needs \(ModelStore.statefulSystem) or later")
        }
        var tokens: [Int32] = []
        var heardUntil = 0
        for window in IndicDecoding.windows(in: samples) {
            let decoded = try decode(window: samples[window])
            var windowTokens = decoded.tokens
            let halves = decoded.looped ? IndicDecoding.retryWindows(window) : []
            if !halves.isEmpty {
                Log.info("\(Self.decoderName) looped in a \(window.count) sample window; decoding its halves")
                windowTokens = try halves.reduce(into: [Int32]()) { merged, half in
                    merged = IndicDecoding.mergeTokenStreams(
                        prefix: merged, suffix: try decode(window: samples[half]).tokens)
                }
            }
            tokens =
                window.lowerBound < heardUntil
                ? IndicDecoding.mergeTokenStreams(prefix: tokens, suffix: windowTokens) : tokens + windowTokens
            heardUntil = window.upperBound
        }
        return IndicDecoding.cleaned(tokenizer.decode(ids: tokens.map(Int.init)))
    }

    /// One window's tokens: the encoder output fills the cross-attention cache, the prompt runs in
    /// one call, then one `step` per token, all on a fresh state.
    @available(macOS 15, iOS 18, *)
    private func decode(window: ArraySlice<Float>) throws -> IndicDecoding.Decode {
        let (features, featureLength) = try preprocess(window)
        let (encoded, frames) = try encode(features, featureLength)
        let state = step.makeState()
        _ = try fill.prediction(
            from: try MLDictionaryFeatureProvider(dictionary: ["encoder": encoded]), using: state)
        let inputs = try StepInputs(validFrames: frames, prompt: prompt)
        let first = try argmax(promptModel.prediction(from: inputs.promptProvider, using: state))
        return try IndicDecoding.greedy(first: first, promptCount: prompt.count, startsWord: wordStarts.contains) {
            token, position in
            inputs.move(token: token, to: position)
            return try argmax(step.prediction(from: inputs.provider, using: state))
        }
    }

    private func preprocess(_ audio: ArraySlice<Float>) throws -> (MLMultiArray, MLMultiArray) {
        let count = IndicDecoding.windowSamples
        let signal = try MLMultiArray(shape: [1, count as NSNumber], dataType: .float32)
        let pointer = signal.dataPointer.assumingMemoryBound(to: Float.self)
        pointer.initialize(repeating: 0, count: count)
        let valid = min(audio.count, count)
        audio.prefix(valid).withUnsafeBufferPointer { samples in
            if let base = samples.baseAddress {
                pointer.update(from: base, count: valid)
            }
        }
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = NSNumber(value: valid)
        let out = try preprocessor.prediction(
            from: MLDictionaryFeatureProvider(dictionary: [
                "audio_signal": MLFeatureValue(multiArray: signal), "audio_length": MLFeatureValue(multiArray: length),
            ]))
        guard let mel = out.featureValue(for: "processed")?.multiArrayValue,
            let melLength = out.featureValue(for: "processed_length")?.multiArrayValue
        else { throw EngineError("the Indic preprocessor gave no features") }
        return (mel, melLength)
    }

    /// The encoder output repacked densely as DecoderKV's `encoder` input ([1, 1024, 188] float16;
    /// Core ML pads the encoder's last axis to 192), and the number of valid frames.
    private func encode(_ features: MLMultiArray, _ featureLength: MLMultiArray) throws -> (MLMultiArray, Int) {
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = NSNumber(value: featureLength[0].intValue)
        let out = try encoder.prediction(
            from: MLDictionaryFeatureProvider(dictionary: [
                "features": MLFeatureValue(multiArray: features), "features_length": MLFeatureValue(multiArray: length),
            ]))
        guard let encoded = out.featureValue(for: "encoder")?.multiArrayValue, encoded.dataType == .float16 else {
            throw EngineError("the Indic encoder gave no float16 output")
        }
        let frames =
            out.featureValue(for: "encoder_length")?.multiArrayValue?[0].intValue
            ?? IndicDecoding.encoderFrames
        let hidden = encoded.shape[1].intValue
        let steps = IndicDecoding.encoderFrames
        let dense = try MLMultiArray(shape: [1, hidden as NSNumber, steps as NSNumber], dataType: .float16)
        let source = encoded.dataPointer.assumingMemoryBound(to: Float16.self)
        let target = dense.dataPointer.assumingMemoryBound(to: Float16.self)
        let rowStride = encoded.strides[1].intValue
        let columnStride = encoded.strides[2].intValue
        for row in 0..<hidden {
            for column in 0..<steps {
                target[row * steps + column] = source[row * rowStride + column * columnStride]
            }
        }
        return (dense, min(max(frames, 1), steps))
    }

    private func argmax(_ out: MLFeatureProvider) throws -> Int32 {
        guard let logits = out.featureValue(for: "logits")?.multiArrayValue else {
            throw EngineError("DecoderKV gave no logits")
        }
        guard logits.dataType == .float16 else { throw EngineError("DecoderKV logits are not float16") }
        let values = UnsafeBufferPointer(
            start: logits.dataPointer.assumingMemoryBound(to: Float16.self), count: logits.count)
        var best = 0
        var bestValue = -Float16.greatestFiniteMagnitude
        for (index, value) in values.enumerated() where value > bestValue {
            best = index
            bestValue = value
        }
        return Int32(best)
    }
}

/// DecoderKV `prompt` and `step` inputs for one window; the step's are updated in place from one
/// position to the next.
@available(macOS 15, iOS 18, *)
private final class StepInputs {
    let promptProvider: MLDictionaryFeatureProvider
    let provider: MLDictionaryFeatureProvider
    private let token: MLMultiArray
    private let position: MLMultiArray
    private let selfMask: MLMultiArray
    private var current = -1

    init(validFrames: Int, prompt: [Int32]) throws {
        let positions = IndicDecoding.positions as NSNumber
        let frames = IndicDecoding.encoderFrames
        let promptIds = try MLMultiArray(shape: [1, prompt.count as NSNumber], dataType: .int32)
        let ids = promptIds.dataPointer.assumingMemoryBound(to: Int32.self)
        for (index, id) in prompt.enumerated() {
            ids[index] = id
        }
        token = try MLMultiArray(shape: [1, 1], dataType: .int32)
        position = try MLMultiArray(shape: [1, positions, 1], dataType: .float16)
        selfMask = try MLMultiArray(shape: [1, 1, 1, positions], dataType: .float16)
        let crossMask = try MLMultiArray(shape: [1, 1, 1, frames as NSNumber], dataType: .float16)
        let masked = Float16(IndicDecoding.maskedScore)
        position.dataPointer.assumingMemoryBound(to: Float16.self).initialize(repeating: 0, count: position.count)
        let mask = selfMask.dataPointer.assumingMemoryBound(to: Float16.self)
        mask.initialize(repeating: masked, count: selfMask.count)
        mask.update(repeating: 0, count: prompt.count)  // the prompt's positions are in the cache
        let cross = crossMask.dataPointer.assumingMemoryBound(to: Float16.self)
        for frame in 0..<frames {
            cross[frame] = frame < validFrames ? 0 : masked
        }
        let crossValue = MLFeatureValue(multiArray: crossMask)
        promptProvider = try MLDictionaryFeatureProvider(dictionary: [
            "prompt_ids": MLFeatureValue(multiArray: promptIds), "cross_mask": crossValue,
        ])
        provider = try MLDictionaryFeatureProvider(dictionary: [
            "input_id": MLFeatureValue(multiArray: token), "position": MLFeatureValue(multiArray: position),
            "self_mask": MLFeatureValue(multiArray: selfMask), "cross_mask": crossValue,
        ])
    }

    /// `token` at `next`: the one-hot moves there and the self-attention mask opens it. Steps start
    /// right after the prompt and only ever advance by one, so every earlier position stays open.
    func move(token value: Int32, to next: Int) {
        token.dataPointer.assumingMemoryBound(to: Int32.self)[0] = value
        let onehot = position.dataPointer.assumingMemoryBound(to: Float16.self)
        if current >= 0 {
            onehot[current] = 0
        }
        onehot[next] = 1
        selfMask.dataPointer.assumingMemoryBound(to: Float16.self)[next] = 0
        current = next
    }
}
