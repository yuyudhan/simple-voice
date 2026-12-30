// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/VoiceLevelsTests.swift
// The voice level between the recorder and the keyboard's bars (MB-18): real, in order, never late.

import Foundation
import XCTest

@testable import SvShared

final class VoiceLevelsTests: XCTestCase {
    private func slices(_ sound: [Float], pieces: Int) -> VoiceLevels {
        var slicer = LevelSlicer()
        var start = 0
        while start < sound.count {
            let piece = Array(sound[start ..< min(start + pieces, sound.count)])
            piece.withUnsafeBufferPointer { slicer.add($0, sampleRate: 48_000) }
            start += pieces
        }
        return slicer.levels
    }

    func testAPieceOfSoundBecomesThirtyLevelsASecond() {
        let sound = [Float](repeating: 0.5, count: 48_000)
        XCTAssertEqual(slices(sound, pieces: 4_800).count, 30)
        // The size of the pieces iOS chooses changes nothing.
        XCTAssertEqual(slices(sound, pieces: 1_000), slices(sound, pieces: 4_800))
        XCTAssertEqual(slices(sound, pieces: 4_800).latest.last ?? 0, 0.5, accuracy: 0.001)
    }

    func testSilenceIsZeroAndAWordInsideAPieceShows() {
        XCTAssertEqual(Set(slices([Float](repeating: 0, count: 4_800), pieces: 4_800).latest), [0])
        let word = [Float](repeating: 0, count: 1_600) + [Float](repeating: 0.4, count: 1_600)
            + [Float](repeating: 0, count: 1_600)
        let levels = slices(word, pieces: 4_800).latest
        XCTAssertEqual(levels.count, 3)
        XCTAssertEqual(levels[0], 0)
        XCTAssertEqual(levels[1], 0.4, accuracy: 0.001)
        XCTAssertEqual(levels[2], 0)
    }

    func testTheFeedGivesEachLevelOnceAndHoldsBetweenLooks() {
        var levels = VoiceLevels()
        var feed = LevelFeed()
        levels.append(0.1)
        levels.append(0.2)
        feed.take(levels)
        feed.take(levels)
        levels.append(0.3)
        feed.take(levels)
        XCTAssertEqual([feed.next(), feed.next(), feed.next(), feed.next()], [0.1, 0.2, 0.3, 0.3])
    }

    func testABusyKeyboardSkipsAheadInsteadOfLagging() {
        var levels = VoiceLevels()
        var feed = LevelFeed()
        for index in 1 ... 60 { levels.append(Float(index) / 100) }
        feed.take(levels)
        for index in 61 ... 68 { levels.append(Float(index) / 100) }
        feed.take(levels)
        XCTAssertEqual(feed.next(), 0.63, accuracy: 0.0001)
    }

    func testTheBarsFallWhenTheAppStopsSending() {
        var levels = VoiceLevels()
        var feed = LevelFeed()
        levels.append(0.8)
        feed.take(levels)
        XCTAssertEqual(feed.next(), 0.8)
        for _ in 0 ..< 30 { _ = feed.next() }
        XCTAssertEqual(feed.next(), 0)
    }

    func testTheNextRecordingStartsAfresh() {
        var first = VoiceLevels()
        for _ in 0 ..< 40 { first.append(0.5) }
        var feed = LevelFeed()
        feed.take(first)
        while feed.next() > 0 {}
        var second = VoiceLevels()
        second.append(0.2)
        feed.take(second)
        XCTAssertEqual(feed.next(), 0.2)
    }
}
