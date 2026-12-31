// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/Haptics.swift
// The taps the user feels (MB-20): a light one per key press, a firm one when a recording starts or
// stops, and iOS's error pattern when a dictation fails. iOS plays them only while its own System
// Haptics setting is on, and for a keyboard only with Full Access.

import UIKit

enum HapticMoment: Equatable {
    case key, recordingStarted, recordingStopped, failure
}

/// What plays the taps; tests listen in its place.
@MainActor
protocol HapticOutput: AnyObject {
    func play(_ moment: HapticMoment)
}

@MainActor
final class Haptics {
    private let makeOutput: @MainActor () -> HapticOutput
    /// Exists only while taps are wanted, so a keyboard that may not vibrate never asks iOS to.
    private var output: HapticOutput?

    init(makeOutput: @escaping @MainActor () -> HapticOutput = { SystemHaptics() }) {
        self.makeOutput = makeOutput
    }

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            output = isOn ? makeOutput() : nil
        }
    }

    /// `switchedOn` is the app's "Haptic feedback" switch; `nil`, from a status written before it
    /// existed or one that cannot be read, counts as on.
    static func isAllowed(access: KeyboardAccess, switchedOn: Bool?) -> Bool {
        access != .off && switchedOn != false
    }

    func play(_ moment: HapticMoment) { output?.play(moment) }
}

@MainActor
private final class SystemHaptics: HapticOutput {
    private let key = UIImpactFeedbackGenerator(style: .light)
    private let recording = UIImpactFeedbackGenerator(style: .heavy)
    private let failure = UINotificationFeedbackGenerator()

    init() { key.prepare() }

    func play(_ moment: HapticMoment) {
        switch moment {
        case .key:
            key.impactOccurred()
            // Keeps the motor awake for the next key, so a tap never lags behind fast typing.
            key.prepare()
        case .recordingStarted, .recordingStopped:
            recording.impactOccurred()
        case .failure:
            failure.notificationOccurred(.error)
        }
    }
}
