// FilePath: engine/Tests/EngineCoreChecks/IndicDecodingChecks.swift
// The Indic (Hinglish) decoder runs the prompt in one call, then steps one token at a time through
// DecoderKV's key/value cache. Its loop has to give the tokens FluidAudio's full-sequence loop gave:
// each produced token fed at the next position, stop at <|endoftext|>, and the same 256-position
// limit. Long audio is cut into the same windows and their seams merged the same way.

import EngineCore

@MainActor func checkIndicDecoding() {
    checkGreedy()
    checkWindows()
    checkMerge()
    check(
        IndicDecoding.cleaned(" <|hi|>Kal office aaunga<|endoftext|> ") == "Kal office aaunga",
        "control tokens and the surrounding spaces are dropped")
}

@MainActor private func checkGreedy() {
    let promptCount = 10
    var fed: [(Int32, Int)] = []
    let script: [Int32] = [101, 102, IndicDecoding.endOfText]
    let tokens = IndicDecoding.greedy(first: 100, promptCount: promptCount) { token, position in
        fed.append((token, position))
        return script[position - promptCount]
    }
    check(tokens == [100, 101, 102], "the prompt's token, then each step's, until <|endoftext|>: \(tokens)")
    check(fed.map(\.1) == [10, 11, 12], "each token is fed once, right after the prompt, in order: \(fed.map(\.1))")
    check(fed.map(\.0) == [100, 101, 102], "each produced token is fed back: \(fed.map(\.0))")

    check(
        IndicDecoding.greedy(first: IndicDecoding.endOfText, promptCount: promptCount) { _, _ in 42 }.isEmpty,
        "silence: <|endoftext|> straight after the prompt gives no tokens")

    var steps = 0
    let endless = IndicDecoding.greedy(first: 42, promptCount: promptCount) { _, _ in
        steps += 1
        return 42
    }
    check(
        endless.count == IndicDecoding.positions - promptCount,
        "without <|endoftext|> the output stops where the full-sequence decoder's did: \(endless.count)")
    check(
        steps == IndicDecoding.positions - 1 - promptCount,
        "positions 10 to 254 are stepped, 255 never: \(steps) steps")
}

@MainActor private func checkWindows() {
    let window = IndicDecoding.windowSamples
    check(IndicDecoding.windows(sampleCount: 16_000) == [0..<16_000], "a short clip is one window")
    check(IndicDecoding.windows(sampleCount: window) == [0..<window], "15 s exactly is one window")
    check(
        IndicDecoding.windows(sampleCount: 320_000) == [0..<window, 192_000..<320_000],
        "20 s is two 15 s windows 12 s apart: \(IndicDecoding.windows(sampleCount: 320_000))")
    check(
        IndicDecoding.windows(sampleCount: 500_000) == [0..<window, 192_000..<432_000, 384_000..<500_000],
        "longer audio keeps stepping 12 s: \(IndicDecoding.windows(sampleCount: 500_000))")
}

@MainActor private func checkMerge() {
    check(
        IndicDecoding.mergeTokenStreams(prefix: [1, 2, 3, 4, 5, 6], suffix: [3, 4, 5, 6, 7, 8]) == [
            1, 2, 3, 4, 5, 6, 7, 8,
        ],
        "the tokens both windows heard at the seam are kept once")
    check(
        IndicDecoding.mergeTokenStreams(prefix: [1, 2, 3], suffix: [2, 3, 9]) == [1, 2, 3, 2, 3, 9],
        "a common run shorter than 4 tokens is not trusted: the streams are joined")
    check(IndicDecoding.mergeTokenStreams(prefix: [], suffix: [5]) == [5], "an empty first window keeps the second")
    check(IndicDecoding.mergeTokenStreams(prefix: [5], suffix: []) == [5], "an empty second window keeps the first")
}
