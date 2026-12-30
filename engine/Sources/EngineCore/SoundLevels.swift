// FilePath: engine/Sources/EngineCore/SoundLevels.swift
// Where a 16 kHz recording is loud enough to be speech, in steps of 20 ms.

public struct SoundLevels: Sendable {
    public static let sampleRate = 16_000
    public static let step = sampleRate / 50

    private let levels: [Float]
    private let threshold: Float

    public init(_ samples: [Float]) {
        levels = stride(from: 0, to: samples.count, by: Self.step).map { start in
            let part = samples[start..<min(start + Self.step, samples.count)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
        }
        // A share of the recording's own loudness, so a quiet speaker counts too.
        let sound = levels.filter { $0 > 0 }.sorted()
        threshold = sound.isEmpty ? 0 : min(0.008, max(0.0005, sound[sound.count * 3 / 4] * 0.3))
    }

    /// Seconds of speech in `range`, a range of samples.
    public func speech(in range: Range<Int>) -> Double {
        Double(steps(range).count { levels[$0] > threshold } * Self.step) / Double(Self.sampleRate)
    }

    /// The sample in the middle of the longest pause in `range` that lasts at least `seconds`.
    public func pause(in range: Range<Int>, atLeast seconds: Double) -> Int? {
        var longest = 0..<0
        var start: Int?
        let steps = steps(range)
        for step in steps {
            guard levels[step] <= threshold else {
                start = nil
                continue
            }
            let run = (start ?? step)..<(step + 1)
            start = run.lowerBound
            if run.count > longest.count { longest = run }
        }
        guard Double(longest.count * Self.step) >= seconds * Double(Self.sampleRate) else { return nil }
        return (longest.lowerBound + longest.count / 2) * Self.step
    }

    private func steps(_ range: Range<Int>) -> Range<Int> {
        let end = min(range.upperBound / Self.step, levels.count)
        return min(range.lowerBound / Self.step, end)..<end
    }
}
