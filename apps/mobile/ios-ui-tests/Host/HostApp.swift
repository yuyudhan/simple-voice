// FilePath: apps/mobile/ios-ui-tests/Host/HostApp.swift
// The fields to open the Simple Voice keyboard in: one line, several lines, and one that takes keys
// the way a terminal app does.

import SwiftUI

@main
struct HostApp: App {
    @State private var text = ""
    @State private var lines = ""

    init() {
        // UIKit ends the text cursor's floating with an animation as the app goes to the background,
        // where no animation ever finishes. XCTest would then wait 60 seconds before and after
        // every step in this app.
        let center = NotificationCenter.default
        center.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: nil
        ) { _ in MainActor.assumeIsolated { UIView.setAnimationsEnabled(false) } }
        center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { _ in MainActor.assumeIsolated { UIView.setAnimationsEnabled(true) } }
    }

    var body: some Scene {
        WindowGroup {
            VStack {
                TextField("Type here", text: $text)
                    .accessibilityIdentifier("field")
                    .textFieldStyle(.roundedBorder)
                TextEditor(text: $lines)
                    .accessibilityIdentifier("editor")
                    .frame(height: 90)
                    .border(.gray)
                Terminal()
                    .frame(height: 44)
                Spacer()
            }
            .padding()
            .preferredColorScheme(CommandLine.arguments.contains("-dark") ? .dark : nil)
        }
    }
}
