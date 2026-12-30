// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/RecordingCardTests.swift
// The Lock Screen card is there while something records, and never else.

import Foundation
import XCTest

@testable import SvShared

private final class FakeScreen: CardScreen {
    var cards: [String]
    var refuses = false
    private(set) var staleAt: Date?
    private var count = 0

    init(cards: [String] = []) { self.cards = cards }

    func put(recordingSince: Date, staleAt: Date) -> String? {
        guard !refuses else { return nil }
        count += 1
        cards.append("card \(count)")
        self.staleAt = staleAt
        return cards.last
    }

    func update(_ card: String, recordingSince: Date, staleAt: Date) { self.staleAt = staleAt }

    func takeDown(_ gone: [String]) { cards.removeAll(where: gone.contains) }
}

final class RecordingCardTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testACardLeftByAnEarlierRunGoesAtStart() {
        let screen = FakeScreen(cards: ["left behind", "older still"])
        RecordingCard(screen: screen).show(recordingSince: nil, now: start)
        XCTAssertEqual(screen.cards, [])
    }

    func testARecordingReplacesACardLeftBehind() {
        let screen = FakeScreen(cards: ["left behind"])
        RecordingCard(screen: screen).show(recordingSince: start, now: start)
        XCTAssertEqual(screen.cards, ["card 1"])
    }

    func testTheCardGoesWhenTheRecordingEnds() {
        let screen = FakeScreen()
        let card = RecordingCard(screen: screen)
        card.show(recordingSince: start, now: start)
        card.show(recordingSince: nil, now: start.addingTimeInterval(4))
        XCTAssertEqual(screen.cards, [])
    }

    func testOneRecordingKeepsOneCardAndKeepsItFresh() {
        let screen = FakeScreen()
        let card = RecordingCard(screen: screen)
        for seconds in stride(from: 0.0, through: 60, by: 5) {
            card.show(recordingSince: start, now: start.addingTimeInterval(seconds))
        }
        XCTAssertEqual(screen.cards, ["card 1"])
        XCTAssertEqual(screen.staleAt, start.addingTimeInterval(60 + RecordingCard.freshFor))
    }

    func testACardRefusedInTheBackgroundIsPutUpOnceTheAppIsOpen() {
        let screen = FakeScreen()
        let card = RecordingCard(screen: screen)
        screen.refuses = true
        card.show(recordingSince: start, now: start)
        XCTAssertEqual(screen.cards, [])
        screen.refuses = false
        card.show(recordingSince: start, now: start.addingTimeInterval(5))
        XCTAssertEqual(screen.cards, ["card 1"])
    }

    func testAStaleCardNeverSaysItRecords() {
        let since = start.timeIntervalSince1970 * 1000
        XCTAssertEqual(CardFace.of(recordingSince: since, isStale: false), .recording(since: start))
        XCTAssertEqual(CardFace.of(recordingSince: since, isStale: true), .over)
    }

    func testAReadyCardFromAnOlderBuildDecodesAsOver() throws {
        let old = Data(#"{"endsAt": 1800000000000, "model": "Groq Whisper"}"#.utf8)
        let state = try JSONDecoder().decode(SessionActivityAttributes.ContentState.self, from: old)
        XCTAssertEqual(CardFace.of(recordingSince: state.recordingSince, isStale: false), .over)
    }
}
