// FilePath: engine/Sources/EngineCore/RecordingMotion.swift
// How a dictation moves on screen: the shapes, heights and timing of the desktop pill
// (SimpleVoiceEngine/PillView.swift). The iPhone keyboard compiles this same file for its bar
// (SimpleVoiceKeyboard/RecordingPill.swift), so both move alike. Foundation only.

import Foundation

public enum RecordingMotion {
    // MARK: Bars

    public static let barCount = 11
    public static let barWidth = 3.0
    public static let barSpacing = 2.0
    public static let barCorner = 1.5
    public static let barMin = 3.0
    public static let barMax = 22.0
    /// Bars above this share of their range are the loudest and light up in signal orange.
    public static let hotLevel = 0.62
    /// Opacity of a bar at rest, and at the top of the wave.
    public static let dimOpacity = 0.26
    public static let mutedOpacity = 0.6

    /// The height of a recording bar for `level`, 0...1.
    public static func barHeight(_ level: Double) -> Double {
        barMin + level * (barMax - barMin)
    }

    // MARK: Changes between states

    /// Control points of the cubic every change follows, and how long the pill and its light take.
    public static let ease = (x1: 0.25, y1: 0.8, x2: 0.25, y2: 1.0)
    public static let change = 0.2
    public static let lightChange = 0.15

    // MARK: The on-air light

    public static let breathCycle = 1.6

    /// The light breathes between full and 55 %.
    public static func breath(at time: TimeInterval) -> Double {
        0.775 + 0.225 * cos(2 * .pi * time / breathCycle)
    }

    // MARK: The wave

    public static let waveCycle = 1.2
    private static let waveStagger = 0.08

    /// A wave runs across the bars while the text is being produced.
    public static func wave(bar index: Int, at time: TimeInterval) -> (height: Double, opacity: Double) {
        let offset = (time - Double(index) * waveStagger).truncatingRemainder(dividingBy: waveCycle)
        let progress = (offset < 0 ? offset + waveCycle : offset) / waveCycle
        let rise: Double
        if progress < 0.35 {
            rise = smoothstep(progress / 0.35)
        } else if progress < 0.7 {
            rise = smoothstep(1 - (progress - 0.35) / 0.35)
        } else {
            rise = 0
        }
        return (4 + 6 * rise, dimOpacity + (mutedOpacity - dimOpacity) * rise)
    }

    private static func smoothstep(_ value: Double) -> Double {
        value * value * (3 - 2 * value)
    }

    // MARK: The clock

    /// "0:07".
    public static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let rest = total % 60
        return "\(total / 60):\(rest < 10 ? "0" : "")\(rest)"
    }
}

/// Turns the ~30 Hz level stream into smooth bar heights, one step per displayed frame.
@MainActor
public final class LevelMeter {
    private static let attack = 0.45
    private static let decay = 0.12
    /// Centre bars reach higher than the edges, like a voice envelope.
    private static let profile: [Double] = (0..<RecordingMotion.barCount).map { index in
        let middle = Double(RecordingMotion.barCount - 1) / 2
        return 0.4 + 0.6 * cos((Double(index) - middle) / middle * .pi / 2)
    }

    /// RMS level of the latest audio block, 0...1.
    public var level = 0.0
    private var heights = [Double](repeating: 0, count: RecordingMotion.barCount)
    private var lastTime: TimeInterval?

    public init() {}

    public func reset() {
        level = 0
        heights = [Double](repeating: 0, count: RecordingMotion.barCount)
        lastTime = nil
    }

    /// Eases every bar toward the current level and returns the heights (0...1). The easing is
    /// scaled to 60 Hz frames, so a 120 Hz display moves the bars at the same speed.
    public func advance(to time: TimeInterval) -> [Double] {
        let frames = lastTime.map { min(max((time - $0) * 60, 0), 4) } ?? 1
        lastTime = time
        // Perceived loudness is closer to the square root of the RMS level.
        let target = min(1, level.squareRoot() * 1.25)
        for index in heights.indices {
            let wobble = 0.72 + 0.28 * sin(time * 1000 / (140 + Double(index) * 23) + Double(index) * 1.7)
            let desired = target * Self.profile[index] * wobble
            let rate = desired > heights[index] ? Self.attack : Self.decay
            heights[index] += (desired - heights[index]) * (1 - pow(1 - rate, frames))
        }
        return heights
    }
}
