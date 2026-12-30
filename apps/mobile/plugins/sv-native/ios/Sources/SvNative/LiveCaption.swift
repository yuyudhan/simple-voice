// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/LiveCaption.swift
// Hands the words of the recording under way to the keyboard (LT-1): from the recorder's sound to the
// shared store. Display only; the text that is typed comes from the finished recording.

import Foundation
import SpeechEngine
import SvShared

final class LiveCaption {
    /// More than the widest bar shows; the keyboard cuts the start.
    private static let shownCharacters = 160

    private let speech: SpeechModels
    private let files: SharedFiles?
    private let lock = NSLock()
    private var words: LiveWords?
    /// Which recording is under way: a model may answer after its recording ended.
    private var recording = 0
    private var shared = ""

    init(speech: SpeechModels, files: SharedFiles?) {
        self.speech = speech
        self.files = files
    }

    /// Starts on a new recording. `model` is nil when the user turned the words off.
    func begin(model: String?) {
        end()
        guard let model else { return }
        let started = lock.withLock { recording }
        Task { [weak self, speech] in
            guard let words = await speech.live(model) else { return }
            let taken = self?.lock.withLock { () -> Bool in
                guard self?.recording == started else { return false }
                self?.words = words
                return true
            }
            if taken != true { words.stop() }
        }
    }

    /// The recorder's sound, on its thread.
    func hear(_ sound: UnsafeBufferPointer<Int16>) {
        lock.withLock { words }?.hear(sound)
    }

    /// Passes new words on; called while recording.
    func share() {
        let said = lock.withLock { words }?.words ?? ""
        let shown = String(said.suffix(Self.shownCharacters))
        guard shown != shared else { return }
        shared = shown
        files?.liveWords = shown
    }

    func end() {
        let ended = lock.withLock { () -> LiveWords? in
            recording += 1
            defer { words = nil }
            return words
        }
        ended?.stop()
        shared = ""
        files?.liveWords = ""
    }
}
