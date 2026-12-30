// FilePath: engine/Sources/EngineCore/SpeechGaps.swift
// Finds the stretches of a recording that hold speech but got no words. TinyASR can skip a whole
// sentence of a long recording that it hears well on its own, so those stretches are heard again.

public enum SpeechGaps {
    /// Shorter gaps between two words are ordinary breaths, in samples.
    private static let shortest = SoundLevels.sampleRate
    /// Speech a gap must hold, in seconds: less is a cough or a click.
    private static let leastSpeech = 0.5
    /// Words repeated at a gap's edge start this close to it, in seconds.
    private static let edge = 0.3
    /// A noisy recording could look like speech everywhere; this bounds the extra work.
    private static let most = 32

    /// The sample ranges to hear again, in order. `words` are in time order.
    public static func find(in samples: [Float], words: [TinyAsrPack.Word]) -> [Range<Int>] {
        let levels = SoundLevels(samples)
        let heard = words.map { (sample($0.start, of: samples.count), sample($0.end, of: samples.count)) }
        var gaps: [Range<Int>] = []
        var heardUntil = 0
        for (start, end) in heard + [(samples.count, samples.count)] {
            if start - heardUntil >= shortest, levels.speech(in: heardUntil..<start) >= leastSpeech {
                gaps.append(heardUntil..<start)
            }
            heardUntil = max(heardUntil, end)
        }
        return Array(gaps.prefix(most))
    }

    /// `words` with those `found` in `gap` put in place, without repeating the words at its edges.
    /// `found` is timed from the start of the gap.
    public static func fill(
        _ words: [TinyAsrPack.Word], gap: Range<Int>, with found: [TinyAsrPack.Word]
    ) -> [TinyAsrPack.Word] {
        let start = Double(gap.lowerBound) / Double(SoundLevels.sampleRate)
        let end = Double(gap.upperBound) / Double(SoundLevels.sampleRate)
        var found = found.map { $0.earlier(by: -start) }
        let split = words.firstIndex { $0.start >= end } ?? words.count
        if let first = found.first, split > 0, first.start - start < edge, same(first, words[split - 1]) {
            found.removeFirst()
        }
        if let last = found.last, split < words.count, end - last.end < edge, same(last, words[split]) {
            found.removeLast()
        }
        return Array(words[..<split]) + found + Array(words[split...])
    }

    private static func sample(_ seconds: Double, of count: Int) -> Int {
        min(max(Int(seconds * Double(SoundLevels.sampleRate)), 0), count)
    }

    private static func same(_ one: TinyAsrPack.Word, _ other: TinyAsrPack.Word) -> Bool {
        let letters = { (text: String) in text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return letters(one.text) == letters(other.text)
    }
}
