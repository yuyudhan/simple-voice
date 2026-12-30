// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/RecordingCard.swift
// When the recording's card is on the Lock Screen: while something records, and never else. iOS
// keeps a card after the app that showed it is gone, so every card found is taken down, not only
// the one this run of the app put up.

import Foundation

/// The cards iOS shows for the app; ActivityKit in the app, a list in the tests.
public protocol CardScreen: AnyObject {
    /// Every card of ours on screen, whichever run of the app put it there.
    var cards: [String] { get }
    /// Puts a card up and returns its id, or nil when iOS refuses: it allows that only while the
    /// app is open.
    func put(recordingSince: Date, staleAt: Date) -> String?
    func update(_ card: String, recordingSince: Date, staleAt: Date)
    func takeDown(_ cards: [String])
}

public final class RecordingCard {
    /// How long a card counts as current without an update. The app sends one every 5 seconds.
    public static let freshFor: TimeInterval = 30

    private let screen: CardScreen
    private var current: String?

    public init(screen: CardScreen) {
        self.screen = screen
    }

    /// Shows the recording that started at `recordingSince`, or takes every card down when nil.
    public func show(recordingSince: Date?, now: Date = Date()) {
        guard let recordingSince else {
            clear()
            return
        }
        let staleAt = now.addingTimeInterval(Self.freshFor)
        if let current {
            screen.update(current, recordingSince: recordingSince, staleAt: staleAt)
            return
        }
        clear()
        current = screen.put(recordingSince: recordingSince, staleAt: staleAt)
    }

    private func clear() {
        var cards = screen.cards
        if let current, !cards.contains(current) { cards.append(current) }
        current = nil
        if !cards.isEmpty { screen.takeDown(cards) }
    }
}
