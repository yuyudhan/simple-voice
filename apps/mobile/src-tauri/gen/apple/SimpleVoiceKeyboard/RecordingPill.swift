// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/RecordingPill.swift
// The desktop pill in the keyboard's top bar (MB-18): an on-air light, eleven level bars and a mono
// readout, in the keyboard's own light and dark colours. Heights and timing are the desktop's
// (EngineCore/RecordingMotion.swift).
//
// Only a recording draws frames here, from a display link that lives as long as it does. The wave
// and the breathing light are Core Animation loops, which iOS runs outside the keyboard's process.
// The other states stand still.

import UIKit

final class RecordingPill: UIView {
    private var face: PillFace?
    private var palette: Palette

    private let light = PillLight()
    private let bars = UIView()
    private let barLayers = (0 ..< RecordingMotion.barCount).map { _ in CALayer() }
    private let line = UILabel()
    private let readout = UILabel()

    private let meter = LevelMeter()
    private var feed = LevelFeed()
    private var link: CADisplayLink?
    private var nextLevelAt: TimeInterval = 0

    private static let lightSize: CGFloat = 22
    private static let gap: CGFloat = 9
    private static let trailing: CGFloat = 13
    private static let barsSize = CGSize(
        width: CGFloat(RecordingMotion.barCount) * (RecordingMotion.barWidth + RecordingMotion.barSpacing)
            - RecordingMotion.barSpacing,
        height: RecordingMotion.barMax
    )

    init(palette: Palette) {
        self.palette = palette
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.borderWidth = 1
        addSubview(light)
        for bar in barLayers {
            bar.cornerRadius = RecordingMotion.barCorner
            bar.bounds.size = CGSize(width: RecordingMotion.barWidth, height: RecordingMotion.barMin)
            bars.layer.addSublayer(bar)
        }
        bars.alpha = 0
        addSubview(bars)
        line.font = .systemFont(ofSize: 13)
        addSubview(line)
        readout.alpha = 0
        addSubview(readout)
        apply(palette)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func apply(_ palette: Palette) {
        self.palette = palette
        backgroundColor = palette.key
        layer.borderColor = palette.border.cgColor
        readout.textColor = palette.muted
        Self.still {
            for bar in barLayers { bar.backgroundColor = palette.text.cgColor }
        }
        if let face {
            line.textColor = face.lineColour(palette)
            light.show(face, palette: palette)
        }
    }

    func show(_ next: PillFace) {
        guard next != face else { return }
        let last = face
        face = next
        setWords(next)
        let isSameState = next.isSameState(as: last)
        // The first words of a recording take the bars' place, as on the desktop.
        guard !isSameState || (next.line == nil) != (last?.line == nil) else { return }
        // The first face is simply there; later ones change with the desktop's curve.
        guard last != nil, window != nil else {
            settle(next)
            move(next, from: nil)
            return
        }
        let ease = RecordingMotion.ease
        let change = UIViewPropertyAnimator(
            duration: RecordingMotion.change,
            controlPoint1: CGPoint(x: ease.x1, y: ease.y1),
            controlPoint2: CGPoint(x: ease.x2, y: ease.y2)
        ) { self.settle(next) }
        change.startAnimation()
        if !isSameState { move(next, from: last) }
    }

    /// The keyboard is going away: nothing may keep running, and the next look starts afresh.
    func rest() {
        stopFrames()
        face = nil
    }

    /// The app's latest voice levels.
    func hear(_ levels: VoiceLevels) {
        feed.take(levels)
    }

    /// iOS drops animations with the window, so a face still showing starts its own again.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let face else { return }
        if window == nil { stopFrames() } else { move(face, from: nil) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        let size = Self.lightSize
        let inset = min((bounds.height - size) / 2, 8)
        light.frame = CGRect(x: inset, y: (bounds.height - size) / 2, width: size, height: size)
        placeContent()
    }

    // MARK: Words

    private func setWords(_ face: PillFace) {
        if let text = face.line {
            // A long hint takes a second line; typed text is only a glimpse, as on the desktop. While
            // speaking the newest words matter, so there the start is what gets cut.
            if case .done = face { line.numberOfLines = 1 } else { line.numberOfLines = face.isRecording ? 1 : 2 }
            line.lineBreakMode = face.isRecording ? .byTruncatingHead : .byTruncatingTail
            line.textAlignment = face.isRecording ? .right : .natural
            line.text = text
            line.textColor = face.lineColour(palette)
        }
        guard let text = face.readout else { return }
        let clock = face.isRecording
        let font = clock
            ? UIFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            : UIFont.monospacedSystemFont(ofSize: 9.5, weight: .medium)
        readout.attributedText = NSAttributedString(string: text, attributes: [.font: font, .kern: clock ? 0 : 0.57])
        let size = readout.sizeThatFits(bounds.size)
        let width = max(ceil(size.width), 30)
        readout.textAlignment = .right
        readout.bounds.size = CGSize(width: width, height: ceil(size.height))
        readout.center = CGPoint(x: bounds.width - Self.trailing - width / 2, y: bounds.midY)
    }

    /// Everything that eases from one state to the next.
    private func settle(_ face: PillFace) {
        let showsBars = face.line == nil
        bars.alpha = showsBars ? 1 : 0
        line.alpha = showsBars ? 0 : 1
        readout.alpha = face.readout == nil ? 0 : 1
        placeContent()
    }

    /// The line, or the bars centred, in the room between the light and the readout.
    private func placeContent() {
        let start = light.frame.maxX + Self.gap
        var end = bounds.width - Self.trailing
        if face?.readout != nil {
            end = bounds.width - Self.trailing - readout.bounds.width - Self.gap
            readout.center = CGPoint(x: bounds.width - Self.trailing - readout.bounds.width / 2, y: bounds.midY)
        }
        line.frame = CGRect(x: start, y: 1, width: max(end - start, 0), height: max(bounds.height - 2, 0))
        bars.bounds.size = Self.barsSize
        bars.center = CGPoint(x: (start + end) / 2, y: bounds.midY)
        Self.still {
            for (index, bar) in barLayers.enumerated() {
                let left = Double(index) * (RecordingMotion.barWidth + RecordingMotion.barSpacing)
                bar.position = CGPoint(x: left + RecordingMotion.barWidth / 2, y: Self.barsSize.height / 2)
            }
        }
    }

    // MARK: Motion

    private func move(_ face: PillFace, from last: PillFace?) {
        light.show(face, palette: palette)
        stopFrames()
        switch face {
        case .recording:
            restBars(height: RecordingMotion.barMin, opacity: 1)
            startFrames()
        case .working:
            startWave(eased: last != nil)
        case .starting:
            restBars(height: RecordingMotion.barMin, opacity: RecordingMotion.dimOpacity)
        case .ready, .blocked, .retry, .quiet, .done, .error:
            // The bars fade out where they are and lie down as they go.
            restBars(height: RecordingMotion.barMin, opacity: RecordingMotion.dimOpacity)
        }
    }

    private func restBars(height: Double, opacity: Double) {
        for bar in barLayers {
            let shown = bar.presentation() ?? bar
            let from = (shown.bounds.height, shown.opacity)
            bar.removeAllAnimations()
            set(bar, height: height, opacity: opacity, from: from)
        }
    }

    private func startWave(eased: Bool) {
        let still = UIAccessibility.isReduceMotionEnabled
        for (index, bar) in barLayers.enumerated() {
            let shown = bar.presentation() ?? bar
            let from = (shown.bounds.height, shown.opacity)
            bar.removeAllAnimations()
            let first = RecordingMotion.wave(bar: index, at: 0)
            guard !still else {
                set(bar, height: 7, opacity: RecordingMotion.mutedOpacity, from: from)
                continue
            }
            set(bar, height: first.height, opacity: first.opacity, from: from)
            let begin = bar.convertTime(CACurrentMediaTime(), from: nil) + (eased ? RecordingMotion.change : 0)
            let cycle = RecordingMotion.waveCycle
            bar.add(
                .loop("bounds.size.height", every: cycle, from: begin) { RecordingMotion.wave(bar: index, at: $0).height },
                forKey: "waveHeight")
            bar.add(
                .loop("opacity", every: cycle, from: begin) { RecordingMotion.wave(bar: index, at: $0).opacity },
                forKey: "waveOpacity")
        }
    }

    /// Sets a bar and eases it there from what is on screen now.
    private func set(_ bar: CALayer, height: Double, opacity: Double, from shown: (height: CGFloat, opacity: Float)) {
        Self.still {
            bar.backgroundColor = palette.text.cgColor
            bar.bounds.size.height = height
            bar.opacity = Float(opacity)
        }
        guard window != nil else { return }
        bar.add(.ease("bounds.size.height", from: shown.height), forKey: "height")
        bar.add(.ease("opacity", from: shown.opacity), forKey: "opacity")
    }

    // MARK: Frames

    private func startFrames() {
        meter.reset()
        feed = LevelFeed()
        nextLevelAt = 0
        guard window != nil else { return }
        let link = CADisplayLink(target: FrameTarget(self), selector: #selector(FrameTarget.frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopFrames() {
        link?.invalidate()
        link = nil
    }

    fileprivate func draw(at time: TimeInterval) {
        // One level each thirtieth of a second; after a stall it goes on from now.
        if time - nextLevelAt > 0.2 { nextLevelAt = time }
        while nextLevelAt <= time {
            meter.level = Double(feed.next())
            nextLevelAt += 1 / VoiceLevels.perSecond
        }
        let still = UIAccessibility.isReduceMotionEnabled
        let heights = meter.advance(to: time)
        Self.still {
            for (bar, level) in zip(barLayers, heights) {
                // With Reduce Motion the bars stand still and brighten with the voice instead.
                bar.bounds.size.height = still ? RecordingMotion.barHeight(0.4) : RecordingMotion.barHeight(level)
                if still {
                    bar.opacity = Float(RecordingMotion.dimOpacity + (1 - RecordingMotion.dimOpacity) * level)
                }
                let colour = level > RecordingMotion.hotLevel ? palette.accent : palette.text
                bar.backgroundColor = colour.cgColor
            }
        }
    }

    private static func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

/// A display link keeps its target alive; this one lets the pill go.
private final class FrameTarget {
    private weak var pill: RecordingPill?

    init(_ pill: RecordingPill) {
        self.pill = pill
    }

    @MainActor @objc func frame(_ link: CADisplayLink) {
        guard let pill else {
            link.invalidate()
            return
        }
        pill.draw(at: link.targetTimestamp)
    }
}

/// The on-air light at the pill's start: a symbol or a dot in a round well.
private final class PillLight: UIView {
    private let symbol = UIImageView()
    private let glow = CALayer()
    private let halo = CALayer()
    private let dot = CALayer()

    private static let symbolConfig = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)

    init() {
        super.init(frame: .zero)
        halo.bounds.size = CGSize(width: 14, height: 14)
        halo.cornerRadius = 7
        dot.bounds.size = CGSize(width: 8, height: 8)
        dot.cornerRadius = 4
        dot.shadowPath = CGPath(ellipseIn: dot.bounds, transform: nil)
        dot.shadowOffset = .zero
        dot.shadowRadius = 4
        glow.addSublayer(halo)
        glow.addSublayer(dot)
        layer.addSublayer(glow)
        layer.borderWidth = 1
        symbol.contentMode = .center
        addSubview(symbol)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        symbol.frame = bounds
        glow.frame = bounds
        halo.position = CGPoint(x: bounds.midX, y: bounds.midY)
        dot.position = halo.position
    }

    func show(_ face: PillFace, palette: Palette) {
        let tint = face.tint(palette)
        let ease = RecordingMotion.ease
        CATransaction.begin()
        CATransaction.setAnimationDuration(window == nil ? 0 : RecordingMotion.lightChange)
        CATransaction.setAnimationTimingFunction(
            CAMediaTimingFunction(controlPoints: Float(ease.x1), Float(ease.y1), Float(ease.x2), Float(ease.y2)))
        dot.backgroundColor = tint.cgColor
        dot.shadowColor = tint.cgColor
        dot.shadowOpacity = face.isRecording ? 0.55 : 0
        dot.opacity = face.symbol == nil ? 1 : 0
        halo.backgroundColor = tint.cgColor
        halo.opacity = face.isRecording ? 0.2 : 0
        CATransaction.commit()

        glow.removeAnimation(forKey: "breath")
        if face.isRecording, window != nil, !UIAccessibility.isReduceMotionEnabled {
            let begin = glow.convertTime(CACurrentMediaTime(), from: nil)
            glow.add(
                .loop("opacity", every: RecordingMotion.breathCycle, from: begin) { RecordingMotion.breath(at: $0) },
                forKey: "breath")
        }

        layer.borderColor = palette.border.cgColor
        let image = face.symbol.flatMap { UIImage(systemName: $0, withConfiguration: Self.symbolConfig) }
        let change = {
            self.symbol.image = image
            self.symbol.tintColor = tint
            self.backgroundColor = face.well(palette)
        }
        guard window != nil else { return change() }
        UIView.transition(
            with: self, duration: RecordingMotion.lightChange, options: [.transitionCrossDissolve, .beginFromCurrentState],
            animations: change)
    }
}

extension CAAnimation {
    /// One change along the desktop's curve.
    fileprivate static func ease(_ keyPath: String, from value: Any) -> CAAnimation {
        let ease = RecordingMotion.ease
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = value
        animation.duration = RecordingMotion.change
        animation.timingFunction = CAMediaTimingFunction(
            controlPoints: Float(ease.x1), Float(ease.y1), Float(ease.x2), Float(ease.y2))
        return animation
    }

    /// Repeats one sampled cycle of `value` until removed.
    fileprivate static func loop(
        _ keyPath: String, every cycle: TimeInterval, from begin: CFTimeInterval, _ value: (TimeInterval) -> Double
    ) -> CAAnimation {
        let steps = 24
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = (0 ... steps).map { value(cycle * Double($0) / Double(steps)) }
        animation.duration = cycle
        animation.beginTime = begin
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }
}
