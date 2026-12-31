// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/KeyboardViewController.swift
// The Simple Voice keyboard for iPhone. By default it is one short bar (MB-14): a mic that has the
// Simple Voice app record and transcribe, then inserts the text at the cursor, and a cancel key
// that throws the recording away. One button opens the full keyboard, for English or developers,
// and folds it again (MB-16). The typing rules match the Android keyboard (KeyboardService.kt); the
// mic flow lives in DictationController, the Developer keys in DeveloperTyping.

import UIKit

final class KeyboardViewController: UIInputViewController {
    private var root: KeyboardView?
    private var topBar: TopBar?
    private var keys: KeysView?
    private var barKeys: BarKeysView?
    private var sizeKey: BarKeysView?
    private var developerKeys: DeveloperKeysView?
    private var dictation: DictationController?
    private lazy var developer = DeveloperTyping(host: self)
    private let haptics = Haptics()
    private var heightConstraint: NSLayoutConstraint?
    /// The keys' own height, so they never stretch with a briefly taller keyboard.
    private var contentHeight: NSLayoutConstraint?
    private lazy var checker = UITextChecker()

    private var layer = Layer.letters
    private var shift = ShiftState.off
    private var lastShiftTap = Date.distantPast
    /// The last key typed a space, so a second one makes a full stop (". ").
    private var lastWasSpace = false
    /// The space before the cursor came from a suggestion or dictation, not the space bar.
    private var autoSpace = false
    /// The letters before the cursor that suggestions would replace.
    private var currentWord = ""
    /// Ctrl was tapped and waits for the next key.
    private var controlHeld = false {
        didSet { developerKeys?.set(controlHeld: controlHeld) }
    }
    /// The app's "Full keyboard" switch, from its status (MB-12).
    private var fullKeyboard: Bool?
    private var choice = KeyboardChoice(from: .standard)
    /// The keyboard is on screen and iOS has connected `textDocumentProxy` to the text field.
    /// Reading the proxy (or `needsInputModeSwitchKey`) outside that time crashes on iOS 27: in
    /// `viewWillAppear` it still points at the previous field, which is gone.
    private(set) var isFieldConnected = false
    /// Between `textWillChange` and `textDidChange` iOS frees the field's old state on a thread of
    /// its own, so a read of the proxy can crash. `textDidChange` then reads the field.
    private var isFieldChanging = false
    private var canReadField: Bool { isFieldConnected && !isFieldChanging }

    private static let doubleTap: TimeInterval = 0.3
    private static let wordLookback = 48
    private static let closingPunctuation: Set<String> = [".", ",", "?", "!", ":", ";"]

    override func viewDidLoad() {
        super.viewDidLoad()
        // The keyboard has its own mic; this hides the system's dictation button beside the globe.
        hasDictationKey = true
        let root = KeyboardView()
        self.root = root
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        // Pinned to the bottom with its own height: while iOS briefly presents the keyboard too
        // tall, the keys stay put at the bottom instead of stretching with it.
        let rootHeight = root.heightAnchor.constraint(equalToConstant: root.preferredHeight)
        NSLayoutConstraint.activate([
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rootHeight,
        ])
        contentHeight = rootHeight
        let palette = Palette.of(traitCollection)
        let topBar = TopBar(palette: palette, delegate: self)
        let keys = KeysView(palette: palette, delegate: self, inputController: self)
        let barKeys = BarKeysView(palette: palette, delegate: self, inputController: self)
        let sizeKey = BarKeysView(palette: palette, delegate: self, inputController: self)
        let developerKeys = DeveloperKeysView(palette: palette, delegate: self)
        root.embed(topBar: topBar, keys: keys, barKeys: barKeys, sizeKey: sizeKey, developerKeys: developerKeys)
        root.apply(palette)
        self.topBar = topBar
        self.keys = keys
        self.barKeys = barKeys
        self.sizeKey = sizeKey
        self.developerKeys = developerKeys
        dictation = DictationController(host: self)

        // Apple's documented way to size a custom keyboard: one height constraint on the
        // controller's own view. Below required, so the system's sizing during rotation and
        // presentation wins for a moment instead of breaking the layout.
        let height = view.heightAnchor.constraint(equalToConstant: root.preferredHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitVerticalSizeClass.self]) {
            (controller: KeyboardViewController, _: UITraitCollection) in
            controller.traitsChanged()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Hidden until iOS settles on the height; viewDidLayoutSubviews fades it in.
        root?.alpha = 0
        layer = .letters
        shift = .off
        lastWasSpace = false
        autoSpace = false
        controlHeld = false
        isFieldConnected = false
        // Another app's keyboard may have been opened or folded since.
        choice = KeyboardChoice(from: .standard)
        resize()
        keys?.set(layer: layer, shift: shift)
        dictation?.prepare()
    }

    /// iOS opens a custom keyboard at a wrong, taller height and then shrinks it to the
    /// constraint within a few frames (Apple Developer Forums 813579). Showing the keys only once
    /// the height is right turns that visible jump into a short fade.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The Developer keys take one row or two by the width, which a split view changes.
        if let root, heightConstraint?.constant != root.preferredHeight { updateHeight() }
        guard abs(view.bounds.height - (root?.preferredHeight ?? 0)) < 1 else { return }
        reveal()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isFieldConnected = true
        refreshField()
        dictation?.appear()
        // If iOS settles on another height (an unusual host), the keys still show.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.reveal() }
    }

    private func reveal() {
        guard let root, root.alpha == 0 else { return }
        UIView.animate(withDuration: SignalTokens.duration) { root.alpha = 1 }
    }

    override func viewWillDisappear(_ animated: Bool) {
        isFieldConnected = false
        haptics.isOn = false
        keys?.finishTouches()
        barKeys?.finishTouches()
        sizeKey?.finishTouches()
        developerKeys?.finishTouches()
        dictation?.disappear()
        topBar?.rest()
        super.viewWillDisappear(animated)
    }

    override func textWillChange(_ textInput: UITextInput?) {
        isFieldChanging = true
        super.textWillChange(textInput)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        isFieldChanging = false
        refreshField()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        updateContext()
    }

    /// The field may have changed: its return key, the globe key, capitals and suggestions.
    private func refreshField() {
        guard canReadField else { return }
        let returnAction = ReturnAction(textDocumentProxy.returnKeyType)
        keys?.set(returnAction: returnAction)
        barKeys?.set(returnAction: returnAction)
        keys?.set(showsGlobe: needsInputModeSwitchKey)
        barKeys?.set(showsGlobe: needsInputModeSwitchKey)
        root?.setNeedsLayout()
        keys?.set(layer: layer, shift: shift)
        updateContext()
    }

    private func traitsChanged() {
        let palette = Palette.of(traitCollection)
        root?.apply(palette)
        topBar?.apply(palette)
        keys?.apply(palette)
        barKeys?.apply(palette)
        sizeKey?.apply(palette)
        developerKeys?.apply(palette)
        updateHeight()
    }

    /// Shows the view the user left the keyboard in, and asks iOS for its height.
    private func resize() {
        root?.set(size: .of(fullKeyboard: fullKeyboard, choice: choice), canOpen: fullKeyboard != false)
        updateSuggestions()
        updateHeight()
    }

    private func updateHeight() {
        guard let root else { return }
        heightConstraint?.constant = root.preferredHeight
        contentHeight?.constant = root.preferredHeight
    }

    private var isDeveloper: Bool { root?.size == .full(.developer) }

    /// Opens, folds or switches the full keyboard, and remembers it for the next field.
    private func choose(isOpen: Bool, mode: TypingMode) {
        choice = KeyboardChoice(isOpen: isOpen, mode: mode)
        choice.save(to: .standard)
        controlHeld = false
        layer = .letters
        shift = .off
        keys?.set(layer: layer, shift: shift)
        resize()
        updateContext()
    }

    // MARK: Typing

    private func handleKey(_ key: Key) {
        let proxy = textDocumentProxy
        let wasSpace = lastWasSpace
        let wasAutoSpace = autoSpace
        lastWasSpace = false
        autoSpace = false
        let withControl = controlHeld
        if !key.keepsControl { controlHeld = false }
        var textChanged = true
        switch key {
        case .text(let value, _) where withControl && ControlCharacter.of(value) != nil:
            developer.control(value)
        case .text(let value, _):
            let text = shift == .off ? value : value.uppercased()
            // "word ," → "word, ": punctuation joins the word a suggestion or dictation ended.
            if wasAutoSpace && Self.closingPunctuation.contains(text) && spaceBeforeCursor() {
                proxy.deleteBackward()
                proxy.insertText(text + " ")
                autoSpace = true
            } else {
                proxy.insertText(text)
            }
            if shift == .once { shift = .off }
        case .shift:
            let now = Date()
            if shift == .once && now.timeIntervalSince(lastShiftTap) < Self.doubleTap {
                shift = .locked
            } else {
                shift = shift == .off ? .once : .off
            }
            lastShiftTap = now
            textChanged = false
        case .backspace:
            proxy.deleteBackward()
        case .space:
            typeSpace(afterSpace: wasSpace)
        case .returnKey:
            // A keyboard cannot trigger the field's action directly; the host does on a newline.
            proxy.insertText("\n")
        case .nextKeyboard:
            textChanged = false
        case .cancel:
            dictation?.cancelTapped()
            textChanged = false
        case .openKeyboard:
            choose(isOpen: true, mode: choice.mode)
            return
        case .foldKeyboard:
            choose(isOpen: false, mode: choice.mode)
            return
        case .mode(let mode):
            choose(isOpen: true, mode: mode)
            return
        case .escape:
            developer.escape()
        case .tab:
            proxy.insertText("\t")
        case .control:
            controlHeld.toggle()
            textChanged = false
        case .shortcut(let letter):
            developer.control(letter)
        case .arrow(let direction):
            developer.move(direction)
        case .switchLayer(let next, _):
            layer = next
            shift = .off
            textChanged = false
            if next == .letters { updateShiftFromCursor() }
        }
        // Symbols are typed in runs; a space after them goes back to the letters, as on iOS.
        if key == .space && layer != .letters { layer = .letters }
        if textChanged { updateContext() }
        keys?.set(layer: layer, shift: shift)
    }

    /// A second space right after a word ends the sentence: "word  " becomes "word. ".
    private func typeSpace(afterSpace: Bool) {
        let proxy = textDocumentProxy
        let before = Array((proxy.documentContextBeforeInput ?? "").suffix(2))
        let endsWord = before.count == 2 && (before[0].isLetter || before[0].isNumber) && before[1] == " "
        if afterSpace && !isDeveloper && endsWord {
            proxy.deleteBackward()
            proxy.insertText(". ")
            return
        }
        proxy.insertText(" ")
        lastWasSpace = true
    }

    private func spaceBeforeCursor() -> Bool {
        textDocumentProxy.documentContextBeforeInput?.hasSuffix(" ") == true
    }

    private func updateContext() {
        guard canReadField else { return }
        updateShiftFromCursor()
        updateSuggestions()
    }

    /// Capitalises the next letter where the field asks for it (sentence starts, names).
    private func updateShiftFromCursor() {
        guard layer == .letters, shift != .locked else { return }
        shift = wantsCapital() ? .once : .off
        keys?.set(layer: layer, shift: shift)
    }

    private func wantsCapital() -> Bool {
        // Commands and code start in lower case.
        guard !isDeveloper else { return false }
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput ?? ""
        switch proxy.autocapitalizationType ?? .sentences {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return before.last.map { $0.isWhitespace } ?? true
        case .sentences:
            guard let last = before.last else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            guard let end = before.last(where: { !$0.isWhitespace }) else { return true }
            return end == "." || end == "!" || end == "?"
        @unknown default:
            return false
        }
    }

    /// Spelling suggestions from the system checker for the word being typed.
    private func updateSuggestions() {
        guard canReadField else { return }
        let proxy = textDocumentProxy
        let before = String((proxy.documentContextBeforeInput ?? "").suffix(Self.wordLookback))
        currentWord = String(before.reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
        let midWord = proxy.documentContextAfterInput?.first?.isLetter == true
        // The compact bar types nothing, and code is not misspelled English.
        let typing = root?.size == .full(.english)
        guard typing, currentWord.count >= 2, !midWord else {
            topBar?.setSuggestions([])
            return
        }
        let range = NSRange(location: 0, length: (currentWord as NSString).length)
        let language = "en_US"
        let misspelled = checker.rangeOfMisspelledWord(
            in: currentWord, range: range, startingAt: 0, wrap: false, language: language
        )
        guard misspelled.location != NSNotFound else {
            topBar?.setSuggestions([])
            return
        }
        let guesses = checker.guesses(forWordRange: range, in: currentWord, language: language) ?? []
        topBar?.setSuggestions(Array(guesses.prefix(3)))
    }
}

extension KeyboardViewController: KeyButtonDelegate {
    func keyTouched() { haptics.play(.key) }

    func keyTapped(_ key: Key) {
        handleKey(key)
    }

    func keyLongPressed(_ key: Key) {
        switch key {
        case .shift:
            shift = .locked
            keys?.set(layer: layer, shift: shift)
        case .text(_, let alt?):
            handleKey(.text(alt, alt: nil))
        default:
            break
        }
    }

    func spaceDragged(by offset: Int) {
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
        lastWasSpace = false
        autoSpace = false
        updateContext()
    }
}

extension KeyboardViewController: DeveloperTypingHost {
    func showNotice(_ line: String) {
        topBar?.showNotice(line)
    }
}

extension KeyboardViewController: TopBarDelegate {
    func micTapped() {
        dictation?.micTapped()
    }

    func statusTapped() {
        dictation?.statusTapped()
    }

    func suggestionTapped(_ word: String) {
        let proxy = textDocumentProxy
        for _ in currentWord { proxy.deleteBackward() }
        proxy.insertText(word + " ")
        lastWasSpace = false
        updateContext()
        autoSpace = true
    }
}

extension KeyboardViewController: DictationHost {
    func useHaptics(_ allowed: Bool) { haptics.isOn = allowed }

    func playHaptic(_ moment: HapticMoment) { haptics.play(moment) }

    func showStatus(_ face: PillFace) {
        topBar?.setStatus(face)
    }

    func useFullKeyboard(_ allowed: Bool?) {
        guard allowed != fullKeyboard else { return }
        fullKeyboard = allowed
        resize()
    }

    func showMic(_ state: MicState) {
        topBar?.setMic(state)
    }

    func showLevels(_ levels: VoiceLevels) {
        topBar?.setLevels(levels)
    }

    func insertDictation(_ text: String) {
        // Dictations never run into the word before the cursor (D-16 covers the word after).
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let joins = before.last.map { !$0.isWhitespace } ?? false
        textDocumentProxy.insertText(joins ? " " + text : text)
        lastWasSpace = false
        updateContext()
        // Dictated text ends with a space (D-16); a comma typed next joins the last word.
        autoSpace = text.hasSuffix(" ")
    }

    func openApp(_ url: URL, completion: @escaping (Bool) -> Void) {
        guard let context = extensionContext else {
            completion(openThroughApplication(url))
            return
        }
        // NSExtensionContext.open is honoured only for Today widgets; a keyboard gets `false`,
        // so that answer falls through to the application object.
        context.open(url) { [weak self] opened in
            DispatchQueue.main.async {
                completion(opened || self?.openThroughApplication(url) == true)
            }
        }
    }

    /// Keyboards have no API to open their app, but the extension process has a UIApplication at
    /// the end of the responder chain. The old `perform(openURL:)` trick stopped working in
    /// iOS 18 (UIKit makes `openURL:` return NO), so this calls the current
    /// `open(_:options:completionHandler:)` on the object found in the chain.
    private func openThroughApplication(_ url: URL) -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return true
            }
            responder = current.next
        }
        return false
    }
}
