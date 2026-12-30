// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/VoiceLevels.swift
// The voice level on its way from the app's recorder to the keyboard's bars. iOS hands the app
// sound in pieces of up to a tenth of a second, too coarse for bars that follow a voice, so each
// piece becomes several levels, 30 a second as on the desktop, and the keyboard plays them in turn.

import Foundation

/// The latest levels of a recording, as the app shares them.
public struct VoiceLevels: Codable, Equatable {
    public static let perSecond = 30.0
    /// Enough to cover the time between two looks, no more: each look reads all of it.
    static let kept = 8

    /// Levels since the recording began, so the keyboard knows which ones are new.
    public private(set) var count = 0
    /// RMS, 0 to 1, oldest first.
    public private(set) var latest: [Float] = []

    public init() {}

    mutating func append(_ level: Float) {
        count += 1
        latest.append(min(level, 1))
        if latest.count > Self.kept { latest.removeFirst() }
    }
}

/// Cuts the microphone's sound into levels.
public struct LevelSlicer {
    public private(set) var levels = VoiceLevels()
    private var sum: Float = 0
    private var samples = 0

    public init() {}

    public mutating func add(_ sound: UnsafeBufferPointer<Float>, sampleRate: Double) {
        let length = max(Int(sampleRate / VoiceLevels.perSecond), 1)
        for sample in sound {
            sum += sample * sample
            samples += 1
            if samples >= length {
                levels.append((sum / Float(samples)).squareRoot())
                sum = 0
                samples = 0
            }
        }
    }
}

/// The keyboard's side: takes what the app shared and gives one level at a time.
public struct LevelFeed {
    /// About a fifth of a second: further behind, the bars would lag the voice.
    private static let backlog = 6
    /// Without a new level for this many steps the recording has stopped sending.
    private static let patience = 15

    private var seen = 0
    private var waiting: [Float] = []
    private var current: Float = 0
    private var missed = 0

    public init() {}

    public mutating func take(_ levels: VoiceLevels) {
        // A lower count is another recording's.
        let new = levels.count >= seen ? levels.count - seen : levels.count
        seen = levels.count
        waiting += levels.latest.suffix(new)
        if waiting.count > Self.backlog { waiting.removeFirst(waiting.count - Self.backlog) }
    }

    /// The level for the next thirtieth of a second.
    public mutating func next() -> Float {
        if waiting.isEmpty {
            missed += 1
            if missed > Self.patience { current = 0 }
        } else {
            missed = 0
            current = waiting.removeFirst()
        }
        return current
    }
}
