// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/DeveloperTyping.swift
// What the Developer keys do in the text field (MB-17, MB-23). iOS lets a keyboard insert text and move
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
    /// The field found to be a text: its cursor moved.
    private var text: UUID?
    /// The look at what the last key did.
    private var arrival: DispatchWorkItem?
    /// What a key did is not known yet: a move between lines, a deletion or a control character. Other
    /// keys wait.
    private var isCrossing = false
    private var waiting: [(key: Key, action: () -> Void)] = []
    /// Lines a page key still has to go, and whether it got anywhere.
    private var linesLeft = 0
    private var hasMoved = false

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

    /// While the cursor is under way, keeps what `key` does until it has arrived; a page move ends early
    /// for it. A held key repeats faster than the cursor arrives, so it waits only once.
    func isWaiting(with key: Key, _ action: @escaping () -> Void) -> Bool {
        guard isCrossing else { return false }
        let isHeld = key.repeats && key != .backspace && waiting.last?.key == key
        guard !isHeld else { return true }
        linesLeft = min(linesLeft, 1)
        waiting.append((key, action))
        return true
    }

    func move(_ move: CursorMove) {
        guard let host else { return }
        let proxy = host.textDocumentProxy
        let start = Surroundings(proxy)
        if sendsToTerminal(move.escapeSequence, name: move.name, around: start) { return }
        guard move.crossing(before: start.before, after: start.after) != 0 else {
            host.showNotice(move.isBackwards ? "Start of the line" : "End of the line")
            return
        }
        linesLeft = move.lines
        hasMoved = false
        // In a field not known yet two quick keys could cancel each other out and look like a terminal.
        isCrossing = move.lines > 0 || !isText(proxy)
        step(move, from: start, column: CursorMove.column(start.before))
    }

    private func step(_ move: CursorMove, from start: Surroundings, column: Int) {
        shift(by: move.crossing(before: start.before, after: start.after)) { [weak self] now in
            self?.arrived(move, from: start, at: now, column: column)
        }
    }

    private func arrived(_ move: CursorMove, from start: Surroundings, at now: Surroundings, column: Int) {
        guard let host else { return }
        let proxy = host.textDocumentProxy
        let hadRoom = !(move.isBackwards ? start.before : start.after).isEmpty
        if now == start && hadRoom && !isText(proxy) {
            // A terminal, or a line that reads like the one before: a single character tells.
            guard move.lines > 0 else {
                foundTerminal(sequence: move.escapeSequence)
                settled()
                return
            }
            let probe = move.isBackwards ? -1 : 1
            shift(by: probe) { [weak self] probed in
                guard let self else { return }
                guard probed != start else {
                    foundTerminal(sequence: move.escapeSequence)
                    settled()
                    return
                }
                proxy.adjustTextPosition(byCharacterOffset: -probe)
                text = proxy.documentIdentifier
                arrived(move, from: start, at: now, column: column)
            }
            return
        }
        // iOS ignores a move past either end. From the edge of a line it can also look like none,
        // when the next line reads the same; anywhere else the same text means the cursor stayed.
        let fromEdge = (move.isBackwards ? start.after : start.before).isEmpty
        let moved = now != start || (hadRoom && fromEdge)
        hasMoved = hasMoved || moved
        if moved { text = proxy.documentIdentifier }
        linesLeft -= 1
        if linesLeft > 0 && (moved || fromEdge) {
            step(move, from: now, column: column)
            return
        }
        if hasMoved {
            let offset = move.landing(column: column, before: now.before, after: now.after)
            if offset != 0 {
                shift(by: offset) { [weak self] _ in self?.settled() }
                return
            }
        } else {
            host.showNotice(move.isBackwards ? "Start of the text" : "End of the text")
        }
        settled()
    }

    /// Deletes the character after the cursor: over it, then back.
    func deleteForward() {
        guard let host else { return }
        let proxy = host.textDocumentProxy
        guard (proxy.selectedText ?? "").isEmpty else {
            proxy.deleteBackward()
            return
        }
        let start = Surroundings(proxy)
        if sendsToTerminal(ControlCharacter.forwardDelete, name: "Delete", around: start) { return }
        if isText(proxy) && !start.after.isEmpty {
            proxy.adjustTextPosition(byCharacterOffset: 1)
            proxy.deleteBackward()
            return
        }
        // At the end of what iOS shows, or in what may be a terminal: deleting before the cursor is
        // known to have moved could take the wrong character.
        isCrossing = true
        shift(by: 1) { [weak self] now in
            guard let self else { return }
            if now.isOneCharacter(after: start) {
                text = proxy.documentIdentifier
                proxy.deleteBackward()
            } else if now == start && !start.after.isEmpty {
                foundTerminal(sequence: ControlCharacter.forwardDelete)
            } else if now == start {
                host.showNotice("End of the text")
            }
            settled()
        }
    }

    private func isText(_ proxy: any UITextDocumentProxy) -> Bool {
        proxy.autocorrectionType != .no || text == proxy.documentIdentifier
    }

    private func shift(by offset: Int, then look: @escaping (Surroundings) -> Void) {
        host?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
        afterSettling(look)
    }

    /// Looks at the text around the cursor once iOS has had time to report it. A field that went away
    /// meanwhile takes what was waiting with it.
    private func afterSettling(_ look: @escaping (Surroundings) -> Void) {
        guard let field = host?.textDocumentProxy.documentIdentifier else { return }
        arrival?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let host, host.isFieldConnected, host.textDocumentProxy.documentIdentifier == field else {
                waiting = []
                isCrossing = false
                return
            }
            look(Surroundings(host.textDocumentProxy))
        }
        arrival = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: item)
    }

    private func settled() {
        isCrossing = false
        while !isCrossing, !waiting.isEmpty { waiting.removeFirst().action() }
    }

    /// Whether the field is a terminal, which then gets `sequence` instead of a cursor move.
    private func sendsToTerminal(_ sequence: String, name: String, around start: Surroundings) -> Bool {
        guard let host else { return false }
        let proxy = host.textDocumentProxy
        let isKnown = terminal == proxy.documentIdentifier
        // Inserting would replace the selected text.
        guard (proxy.selectedText ?? "").isEmpty, !isText(proxy), start.isEmpty || isKnown else { return false }
        proxy.insertText(sequence)
        if start.isEmpty { host.showNotice("Sent \(name) · only terminal apps use it") }
        return true
    }

    /// The cursor stayed with text in its way.
    private func foundTerminal(sequence: String) {
        guard let proxy = host?.textDocumentProxy, (proxy.selectedText ?? "").isEmpty else { return }
        terminal = proxy.documentIdentifier
        proxy.insertText(sequence)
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
        isCrossing = true
        afterSettling { [weak self, weak host] now in
            guard let self, let host else { return }
            if now.before.hasSuffix(character) && host.textDocumentProxy.autocorrectionType != .no {
                host.textDocumentProxy.deleteBackward()
                host.showNotice(refusal)
            } else {
                host.showNotice("Sent \(name) · only terminal apps use it")
            }
            settled()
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

    /// Whether the cursor went over exactly the next character: a letter, or a line break, after which
    /// iOS shows the next line only.
    func isOneCharacter(after start: Surroundings) -> Bool {
        guard let next = start.after.first, !next.isNewline else {
            return self != start && (before.last.map(\.isNewline) ?? true)
        }
        return before.last == next && self != start && after.hasPrefix(start.after.dropFirst().prefix(8))
    }

    @MainActor
    init(_ proxy: any UITextDocumentProxy) {
        before = proxy.documentContextBeforeInput ?? ""
        after = proxy.documentContextAfterInput ?? ""
    }
}

extension CursorMove {
    /// The key's name in a notice.
    fileprivate var name: String {
        switch self {
        case .left, .right, .up, .down: return "an arrow key"
        case .lineStart: return "Home"
        case .lineEnd: return "End"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        }
    }
}
