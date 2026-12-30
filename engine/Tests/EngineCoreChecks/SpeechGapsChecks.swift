// FilePath: engine/Tests/EngineCoreChecks/SpeechGapsChecks.swift
// A sentence the model skipped is found by its sound, heard again and put back once; pauses are not.

import EngineCore

@MainActor func checkSpeechGaps() {
    // Speech at 0-2 s, 4-7 s and 9-10 s, with room noise between.
    let samples = (0..<160_000).map { index -> Float in
        let second = Double(index) / 16_000
        let speaks = second < 2 || (4..<7).contains(second) || second >= 9
        return (index % 40 < 20 ? 1 : -1) * (speaks ? 0.1 : 0.0004)
    }
    let first = TinyAsrPack.Word(text: "One", start: 0.1, end: 1.9)
    let middle = TinyAsrPack.Word(text: "two", start: 4.1, end: 6.9)
    let last = TinyAsrPack.Word(text: "three.", start: 9.1, end: 9.9)

    check(SpeechGaps.find(in: samples, words: [first, middle, last]).isEmpty, "a pause is not a gap")
    let gaps = SpeechGaps.find(in: samples, words: [first, last])
    check(gaps == [30_400..<145_600], "speech without words is a gap: \(gaps)")
    check(SpeechGaps.find(in: samples, words: [first, middle]).count == 1, "so is a skipped end")
    check(SpeechGaps.find(in: samples, words: [middle, last]).count == 1, "and a skipped start")

    let again = [
        TinyAsrPack.Word(text: "one", start: 0, end: 0.05),
        TinyAsrPack.Word(text: "two", start: 2.2, end: 5),
        TinyAsrPack.Word(text: "Three", start: 7, end: 7.2),
    ]
    let filled = SpeechGaps.fill([first, last], gap: 30_400..<145_600, with: again)
    check(filled.map(\.text) == ["One", "two", "three."], "edge words are not doubled: \(filled)")
    check(abs(filled[1].start - 4.1) < 0.001, "times are the recording's: \(filled[1].start)")
}
