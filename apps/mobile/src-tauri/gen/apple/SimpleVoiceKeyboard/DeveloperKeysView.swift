// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/DeveloperKeysView.swift
// The Developer keys above the letters (MB-17): one row where the keyboard is wide, two on a phone
// held upright or in a narrow split view, so every key shows without scrolling.
// And the page of keys without letters they open (MB-23).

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
            // The last key fills what its row has left.
            if index == buttons.count - 1 { button.frame.size.width = bounds.width - origin.x }
        }
    }
}

/// The keys page: 48 keys at once, built when it first shows. While Ctrl is held the symbols give
/// way to every Ctrl shortcut.
final class KeysPageView: UIView {
    private weak var delegate: KeyButtonDelegate?
    private var palette: Palette
    private var returnAction = ReturnAction.newline
    private var controlHeld = false
    private var fixed: [KeyButton] = []
    private var symbols: [KeyButton] = []
    private var shortcuts: [KeyButton] = []

    private var built: [KeyButton] { fixed + symbols + shortcuts }

    /// Keys in a row, and the height each keeps before a row takes two rows' keys (a phone on its side).
    private static let columns = 8
    private static let minKeyHeight: CGFloat = 44

    init(palette: Palette, delegate: KeyButtonDelegate) {
        self.palette = palette
        self.delegate = delegate
        super.init(frame: .zero)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func set(isShown: Bool) {
        isHidden = !isShown
        guard isShown, fixed.isEmpty else { return }
        fixed = build(KeyLayout.page)
        symbols = build(KeyLayout.pageSymbols)
        shortcuts = build(KeyLayout.pageShortcuts)
        update()
        setNeedsLayout()
    }

    func set(controlHeld: Bool) {
        self.controlHeld = controlHeld
        update()
    }

    func set(returnAction: ReturnAction) {
        self.returnAction = returnAction
        for button in fixed { button.update(shift: .off, returnAction: returnAction) }
    }

    func apply(_ palette: Palette) {
        self.palette = palette
        for button in built { button.apply(palette) }
    }

    func finishTouches() {
        for button in built { button.finishTouch() }
    }

    private func build(_ keys: [Key]) -> [KeyButton] {
        keys.map { key in
            let button = KeyButton(key: key, palette: palette)
            button.delegate = delegate
            button.update(shift: .off, returnAction: returnAction)
            addSubview(button)
            return button
        }
    }

    private func update() {
        for button in fixed where button.key == .control { button.isHeld = controlHeld }
        for button in symbols { button.isHidden = controlHeld }
        for button in shortcuts { button.isHidden = !controlHeld }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rows = (fixed.count + symbols.count) / Self.columns
        guard rows > 0 else { return }
        let perRow = bounds.height / CGFloat(rows) < Self.minKeyHeight ? 2 : 1
        let columns = Self.columns * perRow
        let size = CGSize(width: bounds.width / CGFloat(columns), height: bounds.height * CGFloat(perRow) / CGFloat(rows))
        for lower in [symbols, shortcuts] {
            for (index, button) in (fixed + lower).enumerated() {
                let origin = CGPoint(
                    x: CGFloat(index % columns) * size.width, y: CGFloat(index / columns) * size.height)
                button.frame = CGRect(origin: origin, size: size)
            }
        }
    }
}
