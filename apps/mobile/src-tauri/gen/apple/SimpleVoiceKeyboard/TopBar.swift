// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/TopBar.swift
// The row above the keys: the pill (the status line, or the recording's bars) or the spelling
// suggestions on the left, the mic on the right. One row, as on Android.

import UIKit

/// The mic button: tap to start, tap to stop (MB-3), or unavailable.
enum MicState {
    case idle, disabled, recording, busy
}

protocol TopBarDelegate: AnyObject {
    /// A finger landed on the mic or a suggestion.
    func keyTouched()
    func micTapped()
    func statusTapped()
    func suggestionTapped(_ word: String)
}

final class TopBar: UIView {
    private weak var delegate: TopBarDelegate?
    private var palette: Palette
    private let status = UIControl()
    private let pill: RecordingPill
    private let suggestions = UIView()
    private let cells = (0..<3).map { _ in SuggestionCell() }
    private let dividers = (0..<2).map { _ in UIView() }
    private let mic = MicButton()
    /// The status, which a notice covers for a moment.
    private var face = PillFace.starting
    private var notice: String?
    private var noticeTimer: Timer?
    private var micState = MicState.disabled
    private var words: [String] = []

    private static let micSize: CGFloat = 38
    /// As tall as the key faces beside the bar; on a tablet no wider than its words need.
    private static let pillInset: CGFloat = 5
    private static let maxPillWidth: CGFloat = 420
    private static let noticeSeconds: TimeInterval = 2.5
    private static let symbolConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)

    init(palette: Palette, delegate: TopBarDelegate) {
        self.palette = palette
        self.delegate = delegate
        pill = RecordingPill(palette: palette)
        super.init(frame: .zero)
        status.addSubview(pill)
        status.isAccessibilityElement = true
        status.accessibilityTraits = .button
        status.addTarget(self, action: #selector(statusTap), for: .touchUpInside)
        addSubview(status)

        for (index, cell) in cells.enumerated() {
            cell.titleLabel?.font = .systemFont(ofSize: 15, weight: index == 0 ? .semibold : .regular)
            cell.titleLabel?.lineBreakMode = .byTruncatingTail
            cell.addTarget(self, action: #selector(touched), for: .touchDown)
            cell.addTarget(self, action: #selector(suggestionTap(_:)), for: .touchUpInside)
            suggestions.addSubview(cell)
        }
        for divider in dividers { suggestions.addSubview(divider) }
        suggestions.isHidden = true
        addSubview(suggestions)

        mic.layer.cornerRadius = Self.micSize / 2
        mic.addTarget(self, action: #selector(touched), for: .touchDown)
        mic.addTarget(self, action: #selector(micTap), for: .touchUpInside)
        addSubview(mic)
        apply(palette)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func apply(_ palette: Palette) {
        self.palette = palette
        pill.apply(palette)
        for cell in cells {
            cell.setTitleColor(palette.text, for: .normal)
            cell.pressedColour = palette.functionKey
        }
        for divider in dividers { divider.backgroundColor = palette.border }
        setMicLook()
        showBar()
    }

    func setStatus(_ face: PillFace) {
        self.face = face
        showBar()
    }

    /// The keyboard is going away: the pill stops moving.
    func rest() {
        pill.rest()
    }

    /// Shows `text` in place of the status or suggestions for a moment, and speaks it to VoiceOver.
    /// A recording, a dictation being sent and Retry keep the bar.
    func showNotice(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text)
        notice = text
        showBar()
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: Self.noticeSeconds, repeats: false) { [weak self] _ in
            self?.notice = nil
            self?.showBar()
        }
    }

    /// The app's latest voice levels.
    func setLevels(_ levels: VoiceLevels) {
        pill.hear(levels)
    }

    func setMic(_ state: MicState) {
        guard state != micState else { return }
        micState = state
        guard window != nil else { return setMicLook() }
        UIView.transition(
            with: mic, duration: RecordingMotion.lightChange,
            options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]
        ) { self.setMicLook() }
    }

    func setSuggestions(_ words: [String]) {
        let shown = Array(words.prefix(cells.count))
        guard shown != self.words else { return }
        self.words = shown
        for (index, cell) in cells.enumerated() {
            let word = index < shown.count ? shown[index] : nil
            cell.setTitle(word, for: .normal)
            cell.accessibilityLabel = word
            cell.isHidden = word == nil
        }
        for (index, divider) in dividers.enumerated() { divider.isHidden = index + 1 >= shown.count }
        setNeedsLayout()
        showBar()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = bounds.height
        let size = Self.micSize
        mic.frame = CGRect(x: bounds.width - 4 - size, y: (height - size) / 2, width: size, height: size)
        let content = CGRect(x: 4, y: 0, width: max(mic.frame.minX - 10, 0), height: height)
        status.frame = content
        suggestions.frame = content

        let width = min(content.width, Self.maxPillWidth)
        pill.frame = CGRect(
            x: content.width - width, y: Self.pillInset, width: width, height: max(height - Self.pillInset * 2, 0))

        let count = max(words.count, 1)
        let cellWidth = content.width / CGFloat(count)
        for (index, cell) in cells.enumerated() {
            cell.frame = CGRect(x: CGFloat(index) * cellWidth, y: 4, width: cellWidth, height: height - 8)
        }
        for (index, divider) in dividers.enumerated() {
            divider.frame = CGRect(x: CGFloat(index + 1) * cellWidth, y: (height - 18) / 2, width: 1, height: 18)
        }
    }

    /// One bar beside the mic: suggestions while a word is being typed, the status otherwise.
    /// Recording, sending and Retry keep the status; suggestions wait until they are done.
    private func showBar() {
        let shownNotice = face.isPinned ? nil : notice
        let shown = shownNotice.map(PillFace.quiet) ?? face
        let showWords = !words.isEmpty && !shown.isPinned
        suggestions.isHidden = !showWords
        status.isHidden = showWords
        status.accessibilityLabel = shown.spoken
        pill.show(shown)
    }

    private func setMicLook() {
        let name = micState == .recording ? "stop.fill" : "mic.fill"
        mic.setImage(UIImage(systemName: name, withConfiguration: Self.symbolConfig), for: .normal)
        let disabled = micState == .disabled
        mic.colours = disabled ? (palette.functionKey, palette.key) : (palette.accent, palette.accentPressed)
        mic.tintColor = disabled ? palette.muted : palette.onAccent
        mic.alpha = micState == .busy ? 0.5 : 1
        mic.accessibilityLabel = micState == .recording ? "Stop dictating" : "Dictate"
    }

    @objc private func touched() { delegate?.keyTouched() }

    @objc private func micTap() {
        UIDevice.current.playInputClick()
        delegate?.micTapped()
    }

    @objc private func statusTap() {
        delegate?.statusTapped()
    }

    @objc private func suggestionTap(_ sender: SuggestionCell) {
        guard let word = sender.title(for: .normal) else { return }
        UIDevice.current.playInputClick()
        delegate?.suggestionTapped(word)
    }
}

/// The mic's disc, a shade further while pressed, like the desktop's buttons.
private final class MicButton: UIButton {
    var colours = (idle: UIColor.clear, pressed: UIColor.clear) {
        didSet { fill() }
    }

    override var isHighlighted: Bool {
        didSet { fill() }
    }

    private func fill() {
        backgroundColor = isHighlighted ? colours.pressed : colours.idle
    }
}

/// A suggestion: plain text on the bar that takes the function-key colour while pressed.
private final class SuggestionCell: UIButton {
    var pressedColour: UIColor = .clear

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? pressedColour : .clear }
    }

    init() {
        super.init(frame: .zero)
        layer.cornerRadius = SignalTokens.radiusControl
        layer.cornerCurve = .continuous
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}
