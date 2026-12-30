// FilePath: apps/mobile/ios-ui-tests/Host/HostApp.swift
// One text field, to open the Simple Voice keyboard in.

import SwiftUI

@main
struct HostApp: App {
    @State private var text = ""

    var body: some Scene {
        WindowGroup {
            TextField("Type here", text: $text)
                .accessibilityIdentifier("field")
                .textFieldStyle(.roundedBorder)
                .padding()
        }
    }
}
