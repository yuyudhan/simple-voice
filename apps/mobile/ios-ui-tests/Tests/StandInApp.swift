// FilePath: apps/mobile/ios-ui-tests/Tests/StandInApp.swift
// Plays the app's side of a dictation for the keyboard, with made-up sound: same shared files, same
// notifications, no microphone and no network. The real app must not run meanwhile.

import Foundation
import XCTest

@testable import SvShared

final class StandInApp {
    /// How loud the made-up speaker is at a moment of the recording, 0 to 1.
    typealias Voice = (TimeInterval) -> Float

    static let silence: Voice = { _ in 0 }
    /// Words of about a third of a second, some louder than others, with short gaps.
    static let speech: Voice = { time in
        let word = abs(sin(time * .pi * 1.6))
        let stress = 0.65 + 0.35 * sin(time * 2.3)
        return Float(0.55 * pow(word, 1.5) * stress)
    }

    private let files: SharedFiles
    private var speaking: DispatchSourceTimer?
    private var lastRequest = ""

    /// The simulator keeps every app's folders beside the test runner's own.
    init() throws {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let containers = home.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let groups = containers.appendingPathComponent("Shared/AppGroup")
        let manager = FileManager.default
        let ours = try manager.contentsOfDirectory(at: groups, includingPropertiesForKeys: nil).first { group in
            manager.fileExists(atPath: group.appendingPathComponent("SimpleVoice/status.json").path)
        }
        let container = try XCTUnwrap(ours, "the app has not shared anything yet")
        files = try SharedFiles.open(
            group: { AppGroupStore.open(container: container) },
            keychain: { .failure(StorageFault(code: "none")) }
        ).get()
    }

    /// A session that is ready to record.
    func ready() {
        let now = Date().timeIntervalSince1970 * 1000
        files.writeStatus(
            SharedStatus(
                line: "Groq Whisper · online", ready: true, needsKey: false, maxSeconds: 300,
                session: SharedStatus.Session(endsAt: now + 600_000, aliveAt: now), recording: nil,
                updatedAt: now, fullKeyboard: true))
    }

    /// Answers the keyboard's `kind` request as the app would once it records or has the text.
    func answer(_ kind: RequestKind, _ reply: ReplyKind, text: String? = nil, message: String? = nil) {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let request = files.takeRequests().last(where: { $0.kind == kind }) {
                lastRequest = request.id
                files.writeReply(KeyboardReply(requestId: request.id, kind: reply, text: text, message: message))
                return
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTFail("the keyboard did not ask to \(kind.rawValue)")
    }

    /// Sound in pieces of a tenth of a second, as iOS hands it to the recorder.
    func speak(_ voice: @escaping Voice) {
        speaking?.cancel()
        let rate = 48_000.0
        var slicer = LevelSlicer()
        var heard = 0
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: 0.1)
        timer.setEventHandler { [files] in
            let piece = (0 ..< Int(rate / 10)).map { index -> Float in
                let time = Double(heard + index) / rate
                return voice(time) * Float(sin(time * 2 * .pi * 180))
            }
            heard += piece.count
            piece.withUnsafeBufferPointer { slicer.add($0, sampleRate: rate) }
            files.levels = slicer.levels
        }
        timer.resume()
        speaking = timer
    }

    /// The words the app has heard so far.
    func hear(_ words: String) { files.liveWords = words }

    func hush() {
        speaking?.cancel()
        speaking = nil
    }
}
