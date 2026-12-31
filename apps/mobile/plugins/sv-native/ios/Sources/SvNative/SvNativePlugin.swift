// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/SvNativePlugin.swift
// Tauri's entry into the Swift side. Rust calls `listen` once with a channel, then `reply` for
// every answer and `refresh` after settings change. Tauri runs these on its IPC queue; the
// session lives on the main thread, so each hops there.

import AVFoundation
import Foundation
import SvShared
import SwiftRs
import Tauri
import UIKit
import WebKit

struct ListenArgs: Decodable {
    let channel: Channel
}

struct ReplyArgs: Decodable {
    let id: UInt64
    /// JSON text, decoded by whoever asked.
    let body: String
}

final class SvNativePlugin: Plugin {
    private(set) var session: SessionController?
    let speech = SpeechModels()

    @objc func listen(_ invoke: Invoke) throws {
        let args = try invoke.parseArgs(ListenArgs.self)
        invoke.resolve()
        DispatchQueue.main.async {
            let session = SessionController(
                core: RustCore(channel: args.channel), speech: self.speech)
            self.session = session
            session.start()
        }
    }

    @objc func reply(_ invoke: Invoke) throws {
        let args = try invoke.parseArgs(ReplyArgs.self)
        invoke.resolve()
        DispatchQueue.main.async {
            self.session?.core.receive(id: args.id, body: Data(args.body.utf8))
        }
    }

    @objc func refresh(_ invoke: Invoke) {
        invoke.resolve()
        DispatchQueue.main.async { self.session?.refreshStatus() }
    }

    // MARK: The session, for the app's screens

    @objc func readySession(_ invoke: Invoke) {
        DispatchQueue.main.async {
            let none = ReadyReport(until: nil, untilStopped: false, openedByKeyboard: false, problem: nil)
            invoke.resolve(self.session?.report ?? none)
        }
    }

    @objc func endReadySession(_ invoke: Invoke) {
        DispatchQueue.main.async {
            self.session?.endSession()
            invoke.resolve()
        }
    }

    // MARK: Keyboard setup (the Settings tab's checklist)

    private static let keyboardId = "dev.yuyudhan.simplevoice.mobile.keyboard"

    @objc func setupStatus(_ invoke: Invoke) {
        // The keyboards a user has added live in the global defaults the app can read.
        let added = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") ?? []
        invoke.resolve(
            [
                "enabled": added.contains(Self.keyboardId),
                "fullAccess": (try? SharedFiles.open().get())?.keyboardWasSeen ?? false,
                "selected": NSNull(),
                "microphone": Self.microphone(),
            ] as JsonObject)
    }

    /// The app's own page in Settings, which lists Keyboards (add Simple Voice, Full Access) and
    /// the microphone switch. Apps cannot open the system Keyboards page directly.
    @objc func openKeyboardSettings(_ invoke: Invoke) {
        DispatchQueue.main.async {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
            invoke.resolve()
        }
    }

    /// iPhone has no keyboard picker apps can show; the globe key switches keyboards.
    @objc func chooseKeyboard(_ invoke: Invoke) {
        invoke.resolve()
    }

    @objc func requestMicrophone(_ invoke: Invoke) {
        guard Self.microphone() == "undetermined" else {
            // Refused before: iOS will not ask again, so open the switch in Settings instead.
            DispatchQueue.main.async {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                invoke.resolve(["microphone": Self.microphone()] as JsonObject)
            }
            return
        }
        AVAudioApplication.requestRecordPermission { _ in
            invoke.resolve(["microphone": Self.microphone()] as JsonObject)
        }
    }

    private static func microphone() -> String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return "granted"
        case .denied: return "denied"
        default: return "undetermined"
        }
    }

    // MARK: Speech models (src/speech.rs)

    // Commands belong in this class, not in an extension in another file: the linker drops a file of
    // this static library that nothing refers to, and Rust then finds no such command.
    // Each answers from a task: a download or a transcription must not hold up the queue Tauri runs
    // commands on.

    @objc func speechReach(_ invoke: Invoke) throws {
        let args = try invoke.parseArgs(ReachArgs.self)
        Task {
            let online = await MainActor.run { self.session?.online ?? true }
            let ready = await speech.ready(args, online: online) { [weak self] in
                DispatchQueue.main.async { self?.session?.refreshStatus() }
            }
            invoke.resolve(SpeechReach(online: online, offersModels: true, readyModels: ready))
        }
    }

    @objc func modelStatus(_ invoke: Invoke) throws {
        let args = try invoke.parseArgs(ModelArgs.self)
        Task { invoke.resolve(await speech.status(args.model, language: args.language)) }
    }

    @objc func downloadModel(_ invoke: Invoke) throws {
        let args = try invoke.parseArgs(DownloadArgs.self)
        settle(invoke) {
            try await self.speech.download(args)
            invoke.resolve()
        }
    }

    @objc func deleteModel(_ invoke: Invoke) throws {
        let args = try invoke.parseArgs(ModelArgs.self)
        settle(invoke) {
            try await self.speech.delete(args.model)
            invoke.resolve()
        }
    }

    @objc func transcribe(_ invoke: Invoke) throws {
        let args = try invoke.parseArgs(TranscribeArgs.self)
        settle(invoke) { invoke.resolve(try await self.speech.transcribe(args)) }
    }

    /// Runs `work`, which resolves `invoke`; an error becomes its rejection.
    private func settle(_ invoke: Invoke, _ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                invoke.reject(error.localizedDescription)
            }
        }
    }
}

/// How the session stands; mirrors `ReadySession` in the plugin's Rust code.
struct ReadyReport: Encodable {
    /// Milliseconds since 1970; nil when the keyboard cannot record right now.
    let until: Double?
    let untilStopped: Bool
    let openedByKeyboard: Bool
    /// Why the microphone did not start.
    let problem: String?
}

@_cdecl("init_plugin_sv_native")
func initPlugin() -> Plugin {
    SvNativePlugin()
}

/// Requests to Rust and their answers, matched by id. Main thread only.
final class RustCore {
    private let channel: Channel
    private var nextId: UInt64 = 1
    private var pending: [UInt64: (Data) -> Void] = [:]

    init(channel: Channel) {
        self.channel = channel
    }

    /// Sends `request`; `done` gets the decoded answer, or nil when Rust's reply does not decode.
    func ask<Answer: Decodable>(
        _ request: NativeAsk, as type: Answer.Type, done: @escaping (Answer?) -> Void
    ) {
        let id = nextId
        nextId += 1
        pending[id] = { data in done(try? JSONDecoder().decode(type, from: data)) }
        do {
            try channel.send(Envelope(id: id, request: request))
        } catch {
            pending.removeValue(forKey: id)
            done(nil)
        }
    }

    func receive(id: UInt64, body: Data) {
        pending.removeValue(forKey: id)?(body)
    }
}

/// What Swift asks Rust; mirrors `NativeRequest` in the plugin's Rust code.
enum NativeAsk {
    case status
    case dictate(wavPath: String, durationMs: Int64)
    case retry(historyId: Int64)
    case notInserted(historyId: Int64)
    /// Take in the recordings an earlier run left; answered with a history id or null.
    case recover(audioDir: String, startedMs: Int64)
}

private struct Envelope: Encodable {
    let id: UInt64
    let request: NativeAsk

    enum Key: String, CodingKey {
        case id, kind, wavPath, durationMs, historyId, audioDir, startedMs
    }

    func encode(to encoder: Encoder) throws {
        var out = encoder.container(keyedBy: Key.self)
        try out.encode(id, forKey: .id)
        switch request {
        case .status:
            try out.encode("status", forKey: .kind)
        case .dictate(let wavPath, let durationMs):
            try out.encode("dictate", forKey: .kind)
            try out.encode(wavPath, forKey: .wavPath)
            try out.encode(durationMs, forKey: .durationMs)
        case .retry(let historyId):
            try out.encode("retry", forKey: .kind)
            try out.encode(historyId, forKey: .historyId)
        case .notInserted(let historyId):
            try out.encode("notInserted", forKey: .kind)
            try out.encode(historyId, forKey: .historyId)
        case .recover(let audioDir, let startedMs):
            try out.encode("recover", forKey: .kind)
            try out.encode(audioDir, forKey: .audioDir)
            try out.encode(startedMs, forKey: .startedMs)
        }
    }
}

/// Rust's answer to `status`.
struct NativeStatus: Decodable {
    let line: String
    let ready: Bool
    let needsKey: Bool
    let maxSeconds: Int
    let sessionMinutes: Int
    /// The "Full keyboard" switch; an older core without it leaves the switch on.
    let fullKeyboard: Bool?
    /// The "Haptic feedback" switch; `nil` counts as on.
    let keyboardHaptics: Bool?
    /// The voice whose words may show while they are spoken.
    let liveModel: String?
}

/// Rust's `Dictation`: `text`, `noSpeech` or `failed`.
struct Dictation: Decodable {
    let kind: String
    let id: Int64?
    let text: String?
    let message: String?
}
