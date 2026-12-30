// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SpeechEngine/LiveWords.swift
// The words of a recording under way, for the keyboard to show (LT-1). Display only, as on the desktop:
// the dictation's text comes from the whole recording, so a problem here ends the words and nothing else.

import Foundation
import Speech

public final class LiveWords: @unchecked Sendable {
    /// More sound than this waiting means the phone cannot keep up: 30 s.
    private static let mostWaiting = 30 * Int(AudioLoader.sampleRate)
    /// Sound goes to the recogniser in pieces of 0.2 s.
    private static let piece = Int(AudioLoader.sampleRate) / 5

    private let lock = NSLock()
    private let sound: AsyncStream<[Float]>.Continuation
    private var gathered: [Float] = []
    private var waiting = 0
    private var newest = ""
    private var listening: Task<Void, Never>?

    init(_ start: @escaping @Sendable () async throws -> any LiveRecognizer) {
        let (pieces, sound) = AsyncStream.makeStream(of: [Float].self)
        self.sound = sound
        listening = Task { [weak self] in
            do {
                let recognizer = try await start()
                await self?.listen(to: pieces, with: recognizer)
                await recognizer.cancel()
            } catch {
                NSLog("no live words: %@", describe(error))
            }
            self?.stop()
        }
    }

    /// Apple Speech, which the app sets up for the phone's own language and region.
    @available(iOS 26, macOS 26, *)
    public convenience init(appleSpeech transcriber: @escaping @Sendable () async throws -> SpeechTranscriber) {
        self.init {
            let transcriber = try await transcriber()
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw EngineError("Apple Speech has no audio format for this language")
            }
            return try await AppleSpeechLive.start(transcriber: transcriber, format: format, language: nil)
        }
    }

    /// What is believed to have been said so far; empty before the first word and after `stop`.
    public var words: String { lock.withLock { newest } }

    /// Takes 16 kHz mono sound, in order.
    public func hear(_ samples: UnsafeBufferPointer<Int16>) {
        lock.withLock {
            gathered.append(contentsOf: samples.lazy.map { Float($0) / 32_768 })
            guard gathered.count >= Self.piece else { return }
            waiting += gathered.count
            if waiting > Self.mostWaiting { sound.finish() } else { sound.yield(gathered) }
            gathered.removeAll(keepingCapacity: true)
        }
    }

    public func stop() {
        sound.finish()
        listening?.cancel()
        lock.withLock { newest = "" }
    }

    private func listen(to pieces: AsyncStream<[Float]>, with recognizer: any LiveRecognizer) async {
        for await piece in pieces {
            lock.withLock { waiting -= piece.count }
            do {
                try await recognizer.append(piece)
            } catch {
                return NSLog("live words ended: %@", describe(error))
            }
            let words = await recognizer.hypothesis().text
            if Task.isCancelled { return }
            lock.withLock { newest = words }
        }
    }
}
