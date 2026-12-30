// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/SessionActivity.swift
// The Live Activity a recording shows on the Lock Screen and in the Dynamic Island. The app
// starts and updates it; the widget extension draws it. ActivityKit matches the two by this
// type's name, so the same file is compiled into both.

import Foundation

#if canImport(ActivityKit)
import ActivityKit

public struct SessionActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Milliseconds since 1970 when the recording started. Optional because builds up to 0.0.7
        /// also showed a card without a recording, and one they left behind must still decode.
        public var recordingSince: Double?

        public init(recordingSince: Double?) {
            self.recordingSince = recordingSince
        }
    }

    public init() {}
}
#endif

/// What the card says: that the microphone records, or only that it no longer does.
public enum CardFace: Equatable {
    case recording(since: Date)
    case over

    /// A stale card is one the app stopped updating: it was closed or suspended, so nothing
    /// records any more and nobody would hear a Stop button.
    public static func of(recordingSince: Double?, isStale: Bool) -> CardFace {
        guard let recordingSince, !isStale else { return .over }
        return .recording(since: Date(timeIntervalSince1970: recordingSince / 1000))
    }
}
