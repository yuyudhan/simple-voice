// FilePath: engine/Sources/EngineCore/IndicDecoding.swift
// The Indic (Hinglish) decode loop around DecoderKV, the decoder exported with a key/value cache in
// Core ML states: the prompt in one call, then one `step` call per token instead of re-running every
// position. The windows, the seam merge and the cleanup are FluidAudio 0.17.4's CanaryManager
// rules, so the text is the one its full-sequence decoder gave.

import Foundation

public enum IndicDecoding {
    /// Decoder positions DecoderKV's self-attention cache holds (prompt and output tokens).
    public static let positions = 256
    /// Encoder frames of a 15 s window: DecoderKV's cross-attention cache length.
    public static let encoderFrames = 188
    /// One window: 15 s at 16 kHz, the preprocessor's fixed input.
    public static let windowSamples = 240_000
    /// Shared audio between adjacent windows of longer audio (3 s).
    public static let overlapSamples = 48_000
    /// `<|endoftext|>` in Flex's tokenizer.
    public static let endOfText: Int32 = 3
    /// NeMo's additive attention mask value for a position that must not be attended.
    public static let maskedScore: Float = -10_000

    /// Greedy decode after the prompt: `first` is the token DecoderKV's `prompt` call predicted
    /// after the `promptCount` prompt tokens, `step(token, position)` runs `token` at `position`
    /// and returns the most likely next token. Stops at `<|endoftext|>` or when the cache is full:
    /// as in the full-sequence decoder, the last position fed is `positions - 2` (the 256th token
    /// is never decoded from), so at most `positions - promptCount` tokens come out.
    public static func greedy(
        first: Int32, promptCount: Int, positions: Int = positions,
        step: (_ token: Int32, _ position: Int) throws -> Int32
    ) rethrows -> [Int32] {
        precondition(promptCount > 0 && promptCount < positions, "the prompt must fit the decoder")
        var output: [Int32] = []
        var next = first
        var position = promptCount
        while next != endOfText {
            output.append(next)
            guard position < positions - 1 else { break }
            next = try step(next, position)
            position += 1
        }
        return output
    }

    /// The sample ranges decoded for `sampleCount` samples: one window up to 15 s, else 15 s
    /// windows every 12 s, skipping a last window that would only repeat the overlap.
    public static func windows(sampleCount: Int) -> [Range<Int>] {
        guard sampleCount > windowSamples else { return [0..<sampleCount] }
        let hop = windowSamples - overlapSamples
        var ranges: [Range<Int>] = []
        var start = 0
        while start < sampleCount {
            let end = min(start + windowSamples, sampleCount)
            if !ranges.isEmpty, end - start <= windowSamples - hop {
                break
            }
            ranges.append(start..<end)
            if end >= sampleCount {
                break
            }
            start += hop
        }
        return ranges
    }

    /// Joins the token streams of two adjacent windows. Both saw the same 3 s of audio at their
    /// seam, so the longest common run (at least `minMatch` tokens) between the last
    /// `windowTokens` of `prefix` and the first `windowTokens` of `suffix` is kept once; without
    /// one the streams are concatenated, as duplicating a few words beats losing them.
    public static func mergeTokenStreams(
        prefix: [Int32], suffix: [Int32], windowTokens: Int = 32, minMatch: Int = 4
    ) -> [Int32] {
        if prefix.isEmpty { return suffix }
        if suffix.isEmpty { return prefix }
        let tail = Array(prefix.suffix(windowTokens))
        let head = Array(suffix.prefix(windowTokens))
        var run = [Int](repeating: 0, count: head.count + 1)
        var bestLength = 0
        var bestHeadEnd = 0
        for i in 1...tail.count {
            var diagonal = 0
            for j in 1...head.count {
                let above = run[j]
                if tail[i - 1] == head[j - 1] {
                    run[j] = diagonal + 1
                    if run[j] > bestLength {
                        bestLength = run[j]
                        bestHeadEnd = j
                    }
                } else {
                    run[j] = 0
                }
                diagonal = above
            }
        }
        guard bestLength >= minMatch else { return prefix + suffix }
        return prefix + suffix.dropFirst(bestHeadEnd)
    }

    /// The transcript from the tokenizer's decoded text: control tokens (`<|...|>`) removed and
    /// the ends trimmed.
    public static func cleaned(_ decoded: String) -> String {
        decoded.replacingOccurrences(of: "<\\|[^|]*\\|>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
