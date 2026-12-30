// FilePath: apps/mobile/ios-ui-tests/Host/Terminal.swift
// Takes typed text without keeping a document, as terminal apps do, and shows the bytes it got.

import SwiftUI
import UIKit

struct Terminal: UIViewRepresentable {
    func makeUIView(context: Context) -> TerminalView { TerminalView() }
    func updateUIView(_ view: TerminalView, context: Context) {}
}

final class TerminalView: UILabel, UIKeyInput {
    var autocorrectionType = UITextAutocorrectionType.no
    var autocapitalizationType = UITextAutocapitalizationType.none
    let hasText = true

    override var canBecomeFirstResponder: Bool { true }

    init() {
        super.init(frame: .zero)
        text = "Terminal"
        font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        backgroundColor = .secondarySystemBackground
        isUserInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityIdentifier = "terminal"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc private func focus() {
        becomeFirstResponder()
    }

    func insertText(_ typed: String) {
        show(typed.utf8.map { String(format: "%02x", $0) }.joined(separator: " "))
    }

    func deleteBackward() {
        show("7f")
    }

    private func show(_ bytes: String) {
        text = text == "Terminal" ? bytes : [text ?? "", bytes].joined(separator: " ")
    }
}
