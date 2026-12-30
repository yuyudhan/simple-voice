// FilePath: engine/Sources/EngineCore/IndicDecoding.swift
// The Indic (Hinglish) decode loop around DecoderKV, the decoder exported with a key/value cache in
// Core ML states: the prompt in one call, then one `step` call per token instead of re-running every
// position. The windows, the seam merge and the cleanup are FluidAudio 0.17.4's CanaryManager
// rules, so the text is the one its full-sequence decoder gave. Unlike FluidAudio, a decode that
// falls into a repetition loop stops there, and its window is decoded again in two halves.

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
    /// A window ends in a pause of at least 0.2 s after its first 6 s: shorter ones give the model
    /// too little context.
    static let shortestPause = 0.2
    static let shortestWindow = 96_000
    /// Speech a window of a long recording must hold, in seconds: less than any word.
    static let leastSpeech = 0.1
    /// `<|endoftext|>` in Flex's tokenizer.
    public static let endOfText: Int32 = 3
    /// NeMo's additive attention mask value for a position that must not be attended.
    public static let maskedScore: Float = -10_000
    /// Copies of one run of tokens allowed back to back; one more is a loop. Greedy decoding has
    /// no temperature fallback, so once it repeats a phrase after a pause it keeps repeating it
    /// until the cache is full, and the rest of the window's speech is lost.
    public static let maxRepeats = 3
    /// Fewest tokens a loop spans, so a short word said a few times ("no no no no") is speech,
    /// not a loop: a one-token run needs 16 copies, a two-token run 8.
    public static let minLoopTokens = 16
    /// Longest run of tokens checked for repetition (a long phrase is about 30 tokens).
    public static let maxLoopUnit = 32

    /// One window's greedy decode.
    public struct Decode: Equatable, Sendable {
        /// The output tokens, with a loop cut back to its first copy.
        public let tokens: [Int32]
        /// The decode stopped on a repetition loop rather than at `<|endoftext|>` or a full cache.
        public let looped: Bool

        public init(tokens: [Int32], looped: Bool) {
            self.tokens = tokens
            self.looped = looped
        }
    }

    /// Greedy decode after the prompt: `first` is the token DecoderKV's `prompt` call predicted
    /// after the `promptCount` prompt tokens, `step(token, position)` runs `token` at `position`
    /// and returns the most likely next token. Stops at `<|endoftext|>`, on a repetition loop
    /// (see `loopEnd`; `startsWord` says which tokens begin a word), or when the cache is full: as
    /// in the full-sequence decoder, the last position fed is `positions - 2` (the 256th token is
    /// never decoded from), so at most `positions - promptCount` tokens come out.
    public static func greedy(
        first: Int32, promptCount: Int, positions: Int = positions,
        startsWord: (Int32) -> Bool,
        step: (_ token: Int32, _ position: Int) throws -> Int32
    ) rethrows -> Decode {
        precondition(promptCount > 0 && promptCount < positions, "the prompt must fit the decoder")
        var output: [Int32] = []
        var next = first
        var position = promptCount
        while next != endOfText {
            output.append(next)
            if let kept = loopEnd(output, startsWord: startsWord) {
                output.removeSubrange(kept...)
                return Decode(tokens: output, looped: true)
            }
            guard position < positions - 1 else { break }
            next = try step(next, position)
            position += 1
        }
        return Decode(tokens: output, looped: false)
    }

    /// When `tokens` ends in more than `maxRepeats` back-to-back copies of one run of up to
    /// `maxLoopUnit` tokens, spanning at least `minLoopTokens`, how many tokens to keep: up to the
    /// end of the first copy; nil otherwise. Checked after every token, so a loop is caught the
    /// moment it qualifies. The copies can start mid-word ("Kya hai kya hai" repeats from "ya",
    /// as "K" and "k" differ), so the cut moves back to the last word start within the first
    /// copy, and the text never ends on part of a word ("Kya hai", not "Kya hai k").
    public static func loopEnd(_ tokens: [Int32], startsWord: (Int32) -> Bool) -> Int? {
        let end = tokens.count
        for unit in 1...maxLoopUnit {
            let copies = max(maxRepeats + 1, (minLoopTokens + unit - 1) / unit)
            let span = copies * unit
            guard span <= end else { continue }
            let start = end - span
            let periodic = (start + unit..<end).allSatisfy { tokens[$0] == tokens[$0 - unit] }
            if periodic {
                let firstCopyEnd = start + unit
                return (start + 1...firstCopyEnd).last { startsWord(tokens[$0]) } ?? firstCopyEnd
            }
        }
        return nil
    }

    /// The sample ranges to decode: one window up to 15 s, else windows that end in a pause, where
    /// no word is cut or heard twice; a long pause gets none. Speech without a pause gets a window
    /// that shares 3 s with the next one, for `mergeTokenStreams`.
    public static func windows(in samples: [Float]) -> [Range<Int>] {
        guard samples.count > windowSamples else { return [0..<samples.count] }
        let levels = SoundLevels(samples)
        var ranges: [Range<Int>] = []
        var start = 0
        while samples.count - start > windowSamples {
            let full = start + windowSamples
            let pause = levels.pause(in: (start + shortestWindow)..<full, atLeast: shortestPause)
            ranges.append(start..<(pause ?? full))
            start = pause ?? full - overlapSamples
        }
        ranges.append(start..<samples.count)
        // Flex writes words of its own ("ji sir ji sir") for a window without any.
        return ranges.filter { levels.speech(in: $0) >= leastSpeech }
    }

    /// The two halves a looping window is decoded again in, sharing `overlapSamples` so their
    /// seam merges like two windows'. Different context breaks the loop more often than not, and
    /// the speech after the loop point is heard again. Empty for a window under twice the overlap
    /// (6 s), whose halves would be little more than the overlap.
    public static func retryWindows(_ window: Range<Int>) -> [Range<Int>] {
        guard window.count >= 2 * overlapSamples else { return [] }
        let half = (window.count + overlapSamples) / 2
        return [window.lowerBound..<window.lowerBound + half, window.upperBound - half..<window.upperBound]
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
