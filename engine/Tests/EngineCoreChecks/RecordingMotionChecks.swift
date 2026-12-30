// FilePath: engine/Tests/EngineCoreChecks/RecordingMotionChecks.swift
// What the recording bars must do on the desktop pill and in the iPhone keyboard: follow the voice,
// lie flat in silence, and move at one speed whatever the display's frame rate.

import EngineCore

@MainActor func checkRecordingMotion() {
    func heights(level: Double, framesPerSecond: Double, seconds: Double) -> [Double] {
        let meter = LevelMeter()
        meter.level = level
        var result: [Double] = []
        for frame in 0...Int(seconds * framesPerSecond) {
            result = meter.advance(to: Double(frame) / framesPerSecond)
        }
        return result
    }

    check(heights(level: 0, framesPerSecond: 60, seconds: 1).allSatisfy { $0 == 0 }, "silence is not flat")

    let quiet = heights(level: 0.02, framesPerSecond: 60, seconds: 1)
    let loud = heights(level: 0.3, framesPerSecond: 60, seconds: 1)
    check(zip(quiet, loud).allSatisfy { $0 < $1 }, "a louder voice must raise every bar")
    check(heights(level: 1, framesPerSecond: 60, seconds: 3).allSatisfy { $0 <= 1 }, "a bar left its range")

    let fast = heights(level: 0.3, framesPerSecond: 120, seconds: 1)
    check(zip(loud, fast).allSatisfy { abs($0 - $1) < 0.03 }, "the frame rate changes the bars' speed")

    let meter = LevelMeter()
    meter.level = 0.5
    for frame in 0..<30 { _ = meter.advance(to: Double(frame) / 60) }
    meter.level = 0
    var falling: [Double] = []
    for frame in 30..<120 { falling = meter.advance(to: Double(frame) / 60) }
    check(falling.allSatisfy { $0 < 0.01 }, "the bars stay up after the voice stops")

    // The keyboard repeats one sampled cycle, so its end must meet its start.
    for bar in 0..<RecordingMotion.barCount {
        let start = RecordingMotion.wave(bar: bar, at: 0)
        let end = RecordingMotion.wave(bar: bar, at: RecordingMotion.waveCycle)
        check(abs(start.height - end.height) < 1e-6, "the wave jumps at bar \(bar)")
    }
    check(RecordingMotion.clock(67) == "1:07", "clock: \(RecordingMotion.clock(67))")
}
