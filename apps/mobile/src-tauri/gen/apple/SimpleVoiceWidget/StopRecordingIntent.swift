// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceWidget/StopRecordingIntent.swift
// The recording card's stop button. A LiveActivityIntent runs in the app's process, where the
// session listens for this Darwin notification. Compiled into the app and the widget; the app
// target cannot import SvShared, so the name is spelled out (Bridge.Note.stopRecording).

import AppIntents
import Foundation

struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop recording"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let name = CFNotificationName("dev.yuyudhan.simplevoice.stopRecording" as CFString)
        CFNotificationCenterPostNotification(center, name, nil, nil, true)
        return .result()
    }
}
