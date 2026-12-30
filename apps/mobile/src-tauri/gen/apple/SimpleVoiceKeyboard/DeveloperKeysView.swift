// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/DeveloperKeysView.swift
// The Developer keys above the letters (MB-17): one row where the keyboard is wide, two on a phone
// held upright or in a narrow split view, so every key shows without scrolling.

import UIKit

final class DeveloperKeysView: UIView {
    private let buttons: [KeyButton]

    /// Points a key needs at least, as Apple asks of anything tapped.
    private static let minKeyWidth: CGFloat = 44

    init(palette: Palette, delegate: KeyButtonDelegate) {
        buttons = KeyLayout.developer.map { KeyButton(key: $0, palette: palette) }
        super.init(frame: .zero)
        for button in buttons {
            button.delegate = delegate
            addSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    static func rows(width: CGFloat) -> Int {
        width >= minKeyWidth * CGFloat(KeyLayout.developer.count) ? 1 : 2
    }

    /// Ctrl waits for the next key.
    func set(controlHeld: Bool) {
        for button in buttons where button.key == .control { button.isHeld = controlHeld }
    }

    func apply(_ palette: Palette) {
        for button in buttons { button.apply(palette) }
    }

    func finishTouches() {
        for button in buttons { button.finishTouch() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rows = Self.rows(width: bounds.width)
        let columns = (buttons.count + rows - 1) / rows
        let size = CGSize(width: bounds.width / CGFloat(columns), height: bounds.height / CGFloat(rows))
        for (index, button) in buttons.enumerated() {
            let origin = CGPoint(x: CGFloat(index % columns) * size.width, y: CGFloat(index / columns) * size.height)
            button.frame = CGRect(origin: origin, size: size)
        }
    }
}
