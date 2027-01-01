// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/KeyboardView.swift
// The keyboard's content: the top bar alone with the compact bar's cancel and globe keys after its
// mic (MB-14), or over the key rows, which the Developer keys join on top (MB-17)
// and the keys page takes the place of (MB-23). The button that
// opens and folds the rows stays at the bar's leading edge in both (MB-16). iPads get taller keys
// and side margins (MB-13). It sits inside the input view iOS gives the controller, pinned to its
// edges; the controller sizes that view with one height constraint (Apple's documented way).
// Replacing the input view itself, or letting it size itself, makes iOS re-measure and grow the
// keyboard on every layout pass.
// It still adopts UIInputViewAudioFeedback, so key clicks play where the system allows them.

import UIKit

final class KeyboardView: UIView, UIInputViewAudioFeedback {
    private var topBar: TopBar?
    private var keys: KeysView?
    private var sizeKey: BarKeysView?
    private var developerKeys: DeveloperKeysView?
    private var keysPage: KeysPageView?
    private var barKeys: BarKeysView?
    private(set) var size = KeyboardSize.compact

    /// iPads get taller keys and side margins that keep the outer keys in reach of the thumbs.
    private var isPad: Bool { traitCollection.userInterfaceIdiom == .pad }
    private var isLandscape: Bool { traitCollection.verticalSizeClass == .compact }

    /// Points of the top bar and of each key row; landscape phones get a shorter keyboard.
    private var barHeight: CGFloat {
        if isPad { return 52 }
        return isLandscape ? 38 : 44
    }
    private var rowHeight: CGFloat {
        if isPad { return 62 }
        return isLandscape ? 40 : 52
    }
    private var developerRowHeight: CGFloat {
        if isPad { return 52 }
        return isLandscape ? 36 : 42
    }
    private var sideMargin: CGFloat { isPad ? 20 : 0 }
    private static let padding: CGFloat = 4

    var enableInputClicksWhenVisible: Bool { true }

    private var contentWidth: CGFloat { bounds.width - sideMargin * 2 }

    private var developerHeight: CGFloat {
        // The keys page is as tall as Developer mode, so going there and back moves nothing.
        guard size == .full(.developer) || size == .full(.keys) else { return 0 }
        return developerRowHeight * CGFloat(DeveloperKeysView.rows(width: contentWidth))
    }

    /// The height the keyboard asks for, for the controller's height constraint: the compact bar
    /// (MB-14) is the top bar alone. The Developer keys make it depend on the width too.
    var preferredHeight: CGFloat {
        let rows: CGFloat = size.showsKeyRows ? 4 : 0
        return Self.padding * 2 + barHeight + developerHeight + rowHeight * rows
    }

    func embed(
        topBar: TopBar, keys: KeysView, barKeys: BarKeysView, sizeKey: BarKeysView, developerKeys: DeveloperKeysView,
        keysPage: KeysPageView
    ) {
        self.topBar = topBar
        self.keys = keys
        self.barKeys = barKeys
        self.sizeKey = sizeKey
        self.developerKeys = developerKeys
        self.keysPage = keysPage
        addSubview(sizeKey)
        addSubview(topBar)
        addSubview(developerKeys)
        addSubview(keys)
        addSubview(keysPage)
        addSubview(barKeys)
        setNeedsLayout()
    }

    /// `canOpen` is the app's "Full keyboard" switch: off also takes the open button away.
    func set(size: KeyboardSize, canOpen: Bool) {
        self.size = size
        sizeKey?.set(keys: canOpen ? [size.showsKeyRows ? .foldKeyboard : .openKeyboard] : [])
        developerKeys?.isHidden = size != .full(.developer)
        keys?.isHidden = !size.showsKeyRows || size == .full(.keys)
        keysPage?.set(isShown: size == .full(.keys))
        barKeys?.set(keys: KeyLayout.barKeys(size))
        setNeedsLayout()
    }

    func apply(_ palette: Palette) {
        backgroundColor = palette.background
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Rows keep their fixed height under the top bar even when the system hands the view
        // more room than it asked for (part of it sits behind the system's globe and mic bar),
        // so keys never stretch. The bar keys, when there are any, sit at the bar's trailing end.
        let width = contentWidth
        let sizeKeyWidth = barHeight * CGFloat(sizeKey?.visibleCount ?? 0)
        let barKeysWidth = barHeight * CGFloat(barKeys?.visibleCount ?? 0)
        sizeKey?.frame = CGRect(x: sideMargin, y: Self.padding, width: sizeKeyWidth, height: barHeight)
        let bar = CGRect(
            x: sideMargin + sizeKeyWidth, y: Self.padding, width: width - sizeKeyWidth - barKeysWidth, height: barHeight
        )
        topBar?.frame = bar
        barKeys?.frame = CGRect(x: bar.maxX, y: bar.minY, width: barKeysWidth, height: barHeight)
        let developer = CGRect(x: sideMargin, y: bar.maxY, width: width, height: developerHeight)
        developerKeys?.frame = developer
        keys?.frame = CGRect(x: sideMargin, y: developer.maxY, width: width, height: rowHeight * 4)
        keysPage?.frame = CGRect(x: sideMargin, y: bar.maxY, width: width, height: developerHeight + rowHeight * 4)
    }
}
