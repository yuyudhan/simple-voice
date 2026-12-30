// FilePath: engine/Tests/EngineCoreChecks/IndicDecodingChecks.swift
// The Indic (Hinglish) decoder runs the prompt in one call, then steps one token at a time through
// DecoderKV's key/value cache. Its loop has to give the tokens FluidAudio's full-sequence loop gave:
// each produced token fed at the next position, stop at <|endoftext|>, and the same 256-position
// limit. Long audio is cut into the same windows and their seams merged the same way. A decode that
// loops on one phrase stops with that phrase once, where FluidAudio's ran on until the cache filled.

import EngineCore

@MainActor func checkIndicDecoding() {
    checkGreedy()
    checkLoops()
    checkWindows()
    checkMerge()
    check(
        IndicDecoding.cleaned(" <|hi|>Kal office aaunga<|endoftext|> ") == "Kal office aaunga",
        "control tokens and the surrounding spaces are dropped")
}

/// Every token begins a word.
private func everyWord(_ token: Int32) -> Bool { true }

@MainActor private func checkGreedy() {
    let promptCount = 10
    var fed: [(Int32, Int)] = []
    let script: [Int32] = [101, 102, IndicDecoding.endOfText]
    let tokens = IndicDecoding.greedy(first: 100, promptCount: promptCount, startsWord: everyWord) { token, position in
        fed.append((token, position))
        return script[position - promptCount]
    }.tokens
    check(tokens == [100, 101, 102], "the prompt's token, then each step's, until <|endoftext|>: \(tokens)")
    check(fed.map(\.1) == [10, 11, 12], "each token is fed once, right after the prompt, in order: \(fed.map(\.1))")
    check(fed.map(\.0) == [100, 101, 102], "each produced token is fed back: \(fed.map(\.0))")

    check(
        IndicDecoding.greedy(first: IndicDecoding.endOfText, promptCount: promptCount, startsWord: everyWord) {
            _, _ in 42
        }.tokens.isEmpty,
        "silence: <|endoftext|> straight after the prompt gives no tokens")

    // Never repeats a run of 32 tokens or fewer: the cache limit is what stops it.
    var steps = 0
    let endless = IndicDecoding.greedy(first: 1000, promptCount: promptCount, startsWord: everyWord) { token, _ in
        steps += 1
        return token + 1
    }
    check(!endless.looped, "a decode that never repeats is not a loop")
    check(
        endless.tokens.count == IndicDecoding.positions - promptCount,
        "without <|endoftext|> the output stops where the full-sequence decoder's did: \(endless.tokens.count)")
    check(
        steps == IndicDecoding.positions - 1 - promptCount,
        "positions 10 to 254 are stepped, 255 never: \(steps) steps")
}

/// Decodes `script` (a phrase said once, then the model's continuation) after the prompt.
/// `startsWord` defaults to every token being a whole word.
@MainActor private func decodeScript(
    _ script: [Int32], startsWord: (Int32) -> Bool = everyWord
) -> IndicDecoding.Decode {
    IndicDecoding.greedy(first: script[0], promptCount: 10, startsWord: startsWord) { _, position in
        let index = position - 9
        return index < script.count ? script[index] : IndicDecoding.endOfText
    }
}

@MainActor private func checkLoops() {
    // "Jaise ki hai" then "aaj kal ke baad mein" over and over: the decode ran until the cache
    // was full and that window's remaining speech was lost (T8183).
    let lead: [Int32] = [7, 8, 9]
    let phrase: [Int32] = [20, 21, 22, 23, 24, 25]
    let looping = lead + Array([[Int32]](repeating: phrase, count: 40).joined())
    let decoded = decodeScript(looping)
    check(decoded.looped, "a phrase repeated over and over is a loop")
    check(decoded.tokens == lead + phrase, "the loop is cut back to one copy of its phrase: \(decoded.tokens)")

    let said = lead + phrase + phrase + phrase + [30, 31]
    check(
        decodeScript(said) == IndicDecoding.Decode(tokens: said, looped: false),
        "a phrase said three times in a row is speech and stays")

    let no: [Int32] = [40, 40, 40, 40, 40, 40, 41]
    check(
        decodeScript(no) == IndicDecoding.Decode(tokens: no, looped: false),
        "a short word said several times (\"no no no no\") is under the loop's minimum length")

    let stuck = decodeScript([50] + [Int32](repeating: 51, count: 30))
    check(stuck == IndicDecoding.Decode(tokens: [50, 51], looped: true), "one token repeated is a loop: \(stuck)")

    // "Kya hai" then " kya hai" over and over: "K" (60) differs from " k" (63), so the copies
    // line up from "ya" (61, inside a word); the cut moves back to the word start before it.
    let kya = decodeScript([60, 61, 62] + Array([[Int32]](repeating: [63, 61, 62], count: 20).joined())) {
        $0 != 61
    }
    check(kya == IndicDecoding.Decode(tokens: [60, 61, 62], looped: true), "a loop is never cut mid-word: \(kya)")

    check(IndicDecoding.loopEnd([1, 2, 3], startsWord: everyWord) == nil, "too short to hold a loop")
    let window = IndicDecoding.windowSamples
    check(
        IndicDecoding.retryWindows(0..<window) == [0..<144_000, 96_000..<window],
        "a looping 15 s window is decoded again as two 9 s halves sharing 3 s: \(IndicDecoding.retryWindows(0..<window))"
    )
    check(
        IndicDecoding.retryWindows(192_000..<432_000) == [192_000..<336_000, 288_000..<432_000],
        "a later window's halves stay inside it")
    check(IndicDecoding.retryWindows(0..<80_000).isEmpty, "a window under 6 s is not split")
}

@MainActor private func checkWindows() {
    let window = IndicDecoding.windowSamples
    /// Speech of `seconds`, silent for 0.4 s around each of `pauses`.
    func speech(_ seconds: Int, pauses: [Double] = []) -> [Float] {
        (0..<seconds * 16_000).map { index in
            let quiet = pauses.contains { abs(Double(index) / 16_000 - $0) < 0.2 }
            return quiet ? 0 : (index % 40 < 20 ? 0.1 : -0.1)
        }
    }
    check(IndicDecoding.windows(in: speech(1)) == [0..<16_000], "a short clip is one window")
    check(IndicDecoding.windows(in: speech(15)) == [0..<window], "15 s exactly is one window")
    let endless = IndicDecoding.windows(in: speech(31))
    check(
        endless == [0..<window, 192_000..<432_000, 384_000..<496_000],
        "without a pause, windows share 3 s: \(endless)")
    let paused = IndicDecoding.windows(in: speech(31, pauses: [3, 10, 22]))
    check(
        paused == [0..<160_000, 160_000..<352_000, 352_000..<496_000],
        "a window ends in a pause, and the next begins there: \(paused)")
    let silent = IndicDecoding.windows(in: speech(8) + [Float](repeating: 0, count: 480_000) + speech(8))
    check(
        silent.count == 2 && silent[0].lowerBound == 0 && silent[1].upperBound == 736_000,
        "a long silence is not decoded: \(silent)")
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
