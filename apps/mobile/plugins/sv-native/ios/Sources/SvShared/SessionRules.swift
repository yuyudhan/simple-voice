// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/SessionRules.swift
// When a session lets go of the microphone (MB-7): its time is up, or the phone is locked, and
// nothing is being recorded or written down.

import Foundation

public struct SessionMoment {
    public var endsAt: Date
    public var recordingSince: Date?
    /// Since when a finished recording waits for its text to reach the keyboard.
    public var deliveringSince: Date?
    /// How long that recording is: a long one takes longer to write down.
    public var deliveringSeconds: TimeInterval = 0
    public var maxSeconds: Int
    public var locked: Bool

    public init(
        endsAt: Date, recordingSince: Date? = nil, deliveringSince: Date? = nil, maxSeconds: Int, locked: Bool = false
    ) {
        self.endsAt = endsAt
        self.recordingSince = recordingSince
        self.deliveringSince = deliveringSince
        self.maxSeconds = maxSeconds
        self.locked = locked
    }

    public enum Step: Equatable {
        case keep, finishRecording, end
    }

    /// The keyboard stops a recording at `maxSeconds` (D-13); this long after, it is gone.
    static let stopGrace: TimeInterval = 5
    /// A text that takes longer than this, plus the time it took to say, no longer holds the
    /// microphone. Without the microphone iOS suspends the app before the text is there.
    static let deliveryLimit: TimeInterval = 120

    public func step(now: Date = Date()) -> Step {
        if let recordingSince {
            let limit = TimeInterval(maxSeconds) + Self.stopGrace
            return now.timeIntervalSince(recordingSince) >= limit ? .finishRecording : .keep
        }
        if let deliveringSince, now.timeIntervalSince(deliveringSince) < Self.deliveryLimit + deliveringSeconds { return .keep }
        return locked || now >= endsAt ? .end : .keep
    }
}
