// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/DeveloperTyping.swift
// What the Developer keys do in the text field (MB-17). iOS lets a keyboard insert text and move
// the cursor but never press a key, so Ctrl and Escape insert the control character: a terminal app
// acts on it, any other app would keep it as an invisible character. A writing field gets that one
// taken back out. A field with autocorrection off may be a terminal, where taking it out would
// press Delete, so there the bar says what was sent. No key does nothing without a word.

import UIKit

@MainActor
protocol DeveloperTypingHost: AnyObject {
    var textDocumentProxy: any UITextDocumentProxy { get }
    var hasFullAccess: Bool { get }
    var isFieldConnected: Bool { get }
    /// Says `line` on the bar for a moment.
    func showNotice(_ line: String)
}

@MainActor
final class DeveloperTyping {
    private weak var host: DeveloperTypingHost?

    /// The field found to be a terminal: its cursor stayed where text would have moved.
    private var terminal: UUID?
    /// The look at what the last arrow did.
    private var arrival: DispatchWorkItem?
    private var isCrossing = false

    /// How long iOS gets to report the text around the cursor after a change.
    private static let settle: TimeInterval = 0.15
    private static let needsAccess = "Allow Full Access to copy and paste"

    init(host: DeveloperTypingHost) {
        self.host = host
    }

    func escape() {
        send(ControlCharacter.escape, name: "Escape", refusal: "Escape works only in terminal apps")
    }

    /// Ctrl with a letter. Copy, cut and paste act on the text itself where they can; with nothing
    /// selected, Ctrl+C and Ctrl+X go to the terminal, which stops a program or leaves an editor.
    func control(_ key: String) {
        guard let host, let character = ControlCharacter.of(key) else { return }
        let selected = host.textDocumentProxy.selectedText ?? ""
        let name = "Ctrl+" + key.uppercased()
        switch key.lowercased() {
        case "c" where !selected.isEmpty:
            if copy(selected) { host.showNotice("Copied") }
        case "x" where !selected.isEmpty:
            guard copy(selected) else { return }
            host.textDocumentProxy.deleteBackward()
            host.showNotice("Cut")
        case "v":
            paste()
        case "c":
            send(character, name: name, refusal: "Select the text to copy first")
        case "x":
            send(character, name: name, refusal: "Select the text to cut first")
        default:
            send(character, name: name, refusal: "\(name) works only in terminal apps")
        }
    }

    func move(_ direction: ArrowDirection) {
        guard let host, !isCrossing else { return }
        let proxy = host.textDocumentProxy
        let start = Surroundings(proxy)
        let maybeTerminal = proxy.autocorrectionType == .no
        if maybeTerminal && (start.isEmpty || terminal == proxy.documentIdentifier) {
            proxy.insertText(direction.escapeSequence)
            if start.isEmpty { host.showNotice("Sent an arrow key · only terminal apps use it") }
            return
        }
        isCrossing = direction == .up || direction == .down
        proxy.adjustTextPosition(byCharacterOffset: direction.crossing(before: start.before, after: start.after))
        arrival?.cancel()
        let look = DispatchWorkItem { [weak self] in
            self?.arrived(direction, from: start, maybeTerminal: maybeTerminal)
        }
        arrival = look
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: look)
    }

    private func arrived(_ direction: ArrowDirection, from start: Surroundings, maybeTerminal: Bool) {
        isCrossing = false
        guard let host, host.isFieldConnected else { return }
        let proxy = host.textDocumentProxy
        let now = Surroundings(proxy)
        let backwards = direction == .left || direction == .up
        guard now == start else {
            let column = ArrowDirection.column(start.before)
            let offset = direction.landing(column: column, before: now.before, after: now.after)
            if offset != 0 { proxy.adjustTextPosition(byCharacterOffset: offset) }
            return
        }
        if maybeTerminal && !(backwards ? start.before : start.after).isEmpty {
            terminal = proxy.documentIdentifier
            proxy.insertText(direction.escapeSequence)
        } else {
            host.showNotice(backwards ? "Start of the text" : "End of the text")
        }
    }

    /// Inserts a control character for a terminal, and takes it out again where it lands in a text.
    private func send(_ character: String, name: String, refusal: String) {
        guard let host else { return }
        // Inserting would replace the selected text.
        guard (host.textDocumentProxy.selectedText ?? "").isEmpty else {
            host.showNotice(refusal)
            return
        }
        host.textDocumentProxy.insertText(character)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle) { [weak host] in
            guard let host, host.isFieldConnected else { return }
            let proxy = host.textDocumentProxy
            let landed = proxy.documentContextBeforeInput?.hasSuffix(character) == true
            if landed && proxy.autocorrectionType != .no {
                proxy.deleteBackward()
                host.showNotice(refusal)
            } else {
                host.showNotice("Sent \(name) · only terminal apps use it")
            }
        }
    }

    private func copy(_ text: String) -> Bool {
        guard let host, host.hasFullAccess else {
            host?.showNotice(Self.needsAccess)
            return false
        }
        UIPasteboard.general.string = text
        return true
    }

    private func paste() {
        guard let host else { return }
        guard host.hasFullAccess else {
            host.showNotice(Self.needsAccess)
            return
        }
        guard UIPasteboard.general.hasStrings else {
            host.showNotice("No text to paste")
            return
        }
        // iOS may ask the user first, and gives nothing when they refuse.
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            host.showNotice("iOS did not allow the paste")
            return
        }
        host.textDocumentProxy.insertText(text)
    }
}

/// The text iOS shows a keyboard around the cursor: at most the paragraph it is in.
private struct Surroundings: Equatable {
    let before: String
    let after: String

    var isEmpty: Bool { before.isEmpty && after.isEmpty }

    @MainActor
    init(_ proxy: any UITextDocumentProxy) {
        before = proxy.documentContextBeforeInput ?? ""
        after = proxy.documentContextAfterInput ?? ""
    }
}
