// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/Palette.swift
// Which Signal token (SvShared/SignalTokens.swift) each part of the keyboard takes in each theme.
// The keyboard is a surface with keys lifted one step above it.

import UIKit

struct Palette {
    /// Keyboard background: light `--surface`, dark `--bg`.
    let background: UIColor
    /// Letter keys: light `--panel`, dark `--surface-hover`.
    let key: UIColor
    /// Shift, backspace, layer and return keys: light `--surface-hover`, dark `--border-strong`.
    let functionKey: UIColor
    let border: UIColor
    let text: UIColor
    let muted: UIColor
    /// The long-press character in a key's corner: light `--faint`, dark `--muted`.
    let hint: UIColor
    let accent: UIColor
    /// The accent held down: `--accent-hover`.
    let accentPressed: UIColor
    let onAccent: UIColor
    let success: UIColor
    let warning: UIColor
    let danger: UIColor

    static func of(_ traits: UITraitCollection) -> Palette {
        traits.userInterfaceStyle == .dark ? dark : light
    }

    private static let light = Palette(
        .light, background: \.surface, key: \.panel, functionKey: \.surfaceHover, hint: \.faint
    )

    private static let dark = Palette(
        .dark, background: \.bg, key: \.surfaceHover, functionKey: \.borderStrong, hint: \.muted
    )

    private typealias Token = KeyPath<SignalTokens, UInt32>

    private init(_ tokens: SignalTokens, background: Token, key: Token, functionKey: Token, hint: Token) {
        self.background = Self.colour(tokens[keyPath: background])
        self.key = Self.colour(tokens[keyPath: key])
        self.functionKey = Self.colour(tokens[keyPath: functionKey])
        self.hint = Self.colour(tokens[keyPath: hint])
        border = Self.colour(tokens.border)
        text = Self.colour(tokens.text)
        muted = Self.colour(tokens.muted)
        accent = Self.colour(tokens.accent)
        accentPressed = Self.colour(tokens.accentHover)
        onAccent = Self.colour(tokens.onAccent)
        success = Self.colour(tokens.success)
        warning = Self.colour(tokens.warning)
        danger = Self.colour(tokens.danger)
    }

    private static func colour(_ argb: UInt32) -> UIColor {
        func channel(_ shift: UInt32) -> CGFloat { CGFloat((argb >> shift) & 0xFF) / 255 }
        return UIColor(red: channel(16), green: channel(8), blue: channel(0), alpha: channel(24))
    }
}
