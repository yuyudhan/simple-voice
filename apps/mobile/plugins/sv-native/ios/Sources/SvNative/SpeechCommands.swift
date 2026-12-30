// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/SpeechCommands.swift
// The plugin's speech model commands (src/speech.rs). Each answers from a task: a download or a
// transcription must not hold up the queue Tauri runs commands on.

import Foundation
import Tauri

extension SvNativePlugin {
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
