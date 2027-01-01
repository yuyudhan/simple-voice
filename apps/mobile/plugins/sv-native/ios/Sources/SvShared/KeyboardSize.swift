// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/KeyboardSize.swift
// How much room the keyboard takes (MB-12, MB-14, MB-16): one short voice bar, or that bar over the
// key rows, for English writing or for developers. One button on the bar opens and folds the
// keys; the app's "Full keyboard" switch takes that button away.

import Foundation

/// What the open keyboard is for, one tap apart.
public enum TypingMode: String {
    case english
    /// The letters plus Escape, Tab, Ctrl, the usual shortcuts and the arrows.
    case developer
    /// No letters: the keys and symbols a terminal wants, one tap each.
    case keys

    /// Where the bar's mode button goes.
    public var other: TypingMode { self == .english ? .developer : .english }
}

/// The view the user left the keyboard in, kept for the next field and the next app. It lives in
/// the keyboard's own preferences, which it may write without Full Access.
public struct KeyboardChoice: Equatable {
    public var isOpen: Bool
    public var mode: TypingMode

    private static let openKey = "keyboardOpen"
    private static let modeKey = "keyboardMode"

    public init(isOpen: Bool = false, mode: TypingMode = .english) {
        self.isOpen = isOpen
        self.mode = mode
    }

    public init(from defaults: UserDefaults) {
        isOpen = defaults.bool(forKey: Self.openKey)
        mode = defaults.string(forKey: Self.modeKey).flatMap(TypingMode.init) ?? .english
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(isOpen, forKey: Self.openKey)
        defaults.set(mode.rawValue, forKey: Self.modeKey)
    }
}

/// One thing in the keyboard's top bar after the status line.
public enum BarItem: Equatable {
    /// Tap to dictate, tap again to stop and insert the text.
    case mic
    /// Stops the recording and throws it away: nothing is sent or typed.
    case cancel
    /// The globe key, shown only where iOS asks for one.
    case nextKeyboard
    /// Switches between English and Developer.
    case mode
}

/// What the keyboard shows right now.
public enum KeyboardSize: Equatable {
    case compact
    case full(TypingMode)

    /// `fullKeyboard` is the app's switch: off keeps the voice bar whatever was open before. `nil`,
    /// when the app has written no status or it cannot be read, counts as on.
    public static func of(fullKeyboard: Bool?, choice: KeyboardChoice) -> KeyboardSize {
        fullKeyboard != false && choice.isOpen ? .full(choice.mode) : .compact
    }

    /// The full keyboard types with its key rows; the compact bar has none.
    public var showsKeyRows: Bool { self != .compact }

    /// Commands and code: no capitals, no spelling, no full stop after two spaces.
    public var isForCode: Bool { self == .full(.developer) || self == .full(.keys) }

    /// The top bar after the status line, start to end.
    public var barItems: [BarItem] {
        switch self {
        // The other modes have their globe key in the letter rows.
        case .full(.keys): return [.mic, .nextKeyboard, .mode]
        case .full: return [.mic, .mode]
        case .compact: return [.mic, .cancel, .nextKeyboard]
        }
    }
}
