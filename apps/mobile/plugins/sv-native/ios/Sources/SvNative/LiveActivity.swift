// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/LiveActivity.swift
// The recording's Live Activity (MB-7) in ActivityKit; RecordingCard decides when there is one.
// Drawn by the widget extension. Main thread only.

import ActivityKit
import Foundation
import SvShared
import UIKit

final class ActivityScreen: CardScreen {
    private typealias Card = Activity<SessionActivityAttributes>

    private static let exitWait: TimeInterval = 2

    /// Cards being taken down, which the app waits for before it exits.
    private let removals = DispatchGroup()

    var cards: [String] {
        Card.activities.filter { $0.activityState != .dismissed }.map(\.id)
    }

    func put(recordingSince: Date, staleAt: Date) -> String? {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return nil }
        let content = Self.content(recordingSince, staleAt)
        return try? Card.request(attributes: SessionActivityAttributes(), content: content).id
    }

    func update(_ card: String, recordingSince: Date, staleAt: Date) {
        guard let activity = Card.activities.first(where: { $0.id == card }) else { return }
        let content = Self.content(recordingSince, staleAt)
        Task { await activity.update(content) }
    }

    /// Runs as a background task: without the microphone iOS may suspend the app at any moment, and
    /// a card not yet taken down would then stay on the Lock Screen.
    func takeDown(_ cards: [String]) {
        let gone = Card.activities.filter { cards.contains($0.id) }
        guard !gone.isEmpty else { return }
        let background = UIApplication.shared.beginBackgroundTask(withName: "Take the card down")
        removals.enter()
        Task.detached { [removals] in
            for activity in gone { await activity.end(nil, dismissalPolicy: .immediate) }
            removals.leave()
            DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    /// Blocks until the cards are down, for the moment before the app exits.
    func waitForRemovals() {
        _ = removals.wait(timeout: .now() + Self.exitWait)
    }

    private static func content(
        _ recordingSince: Date, _ staleAt: Date
    ) -> ActivityContent<SessionActivityAttributes.ContentState> {
        let state = SessionActivityAttributes.ContentState(recordingSince: recordingSince.timeIntervalSince1970 * 1000)
        return ActivityContent(state: state, staleDate: staleAt)
    }
}
