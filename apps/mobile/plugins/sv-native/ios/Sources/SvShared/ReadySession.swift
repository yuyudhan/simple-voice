// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/ReadySession.swift
// The time the app stays ready to record for the keyboard (MB-7). The session belongs to the user's
// chosen time, not to the microphone: a call, another app or an app restart takes the microphone
// away for a while, and the session takes it back for as long as it had left.

import Foundation

/// The microphone a session holds; AVAudioEngine in the app, a stand-in in the tests.
public protocol SessionMicrophone: AnyObject {
    /// False too when iOS stopped the microphone by itself.
    var running: Bool { get }
    /// Starts from nothing, whatever state iOS left the microphone in. A recording goes on.
    func start() throws
    func stop()
}

public final class ReadySession {
    /// No session is open, or its time is up.
    public struct Over: Error {}

    /// The end of a session that only the user ends.
    public static let untilStopped = Date.distantFuture

    private let microphone: SessionMicrophone
    public private(set) var endsAt: Date?
    /// The session waits to get its microphone back.
    public private(set) var isCut = false

    public init(microphone: SessionMicrophone) {
        self.microphone = microphone
    }

    /// `minutes` is the setting; 0 means until the user turns it off.
    public static func end(minutes: Int, now: Date = Date()) -> Date {
        minutes == 0 ? untilStopped : now.addingTimeInterval(TimeInterval(minutes) * 60)
    }

    public var isOpen: Bool { endsAt != nil }

    /// Starts a session, or gives the one that is open more time.
    public func open(until end: Date) throws {
        if isCut || !microphone.running { try microphone.start() }
        isCut = false
        endsAt = end
    }

    public func extend(until end: Date) {
        if isOpen { endsAt = end }
    }

    /// Goes on with a session that an earlier run of the app did not get to end.
    public func restore(until end: Date, now: Date = Date()) {
        guard !isOpen, end > now else { return }
        endsAt = end
        isCut = true
    }

    /// iOS took the microphone: a call, Siri, another app, or its audio service restarted.
    public func lost() {
        if isOpen { isCut = true }
    }

    /// After this returns the microphone runs for the session.
    public func ensureMicrophone(now: Date = Date()) throws {
        guard let endsAt, endsAt > now else { throw Over() }
        guard isCut || !microphone.running else { return }
        isCut = true
        try microphone.start()
        isCut = false
    }

    public func close() {
        microphone.stop()
        endsAt = nil
        isCut = false
    }
}
