// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/AppleSpeech.swift
// Apple Speech on the phone (MB-4), with SpeechAnalyzer (iOS 26 or later): a voice model of its
// own, and Groq's stand-in while offline. iOS keeps its files; the first use downloads them.

import AVFoundation
import Foundation
import Speech
import SpeechEngine

enum AppleSpeech {
    static let id = "apple-speech"

    static func status(language: String?) async -> SpeechModelStatus {
        guard #available(iOS 26, *) else {
            return SpeechModelStatus(
                status: .unsupported, reason: "Apple Speech needs iOS 26 or later")
        }
        guard let transcriber = await transcriber(language) else {
            return SpeechModelStatus(
                status: .unsupported, reason: SpeechError.unsupported.errorDescription)
        }
        let installed = await AssetInventory.status(forModules: [transcriber]) == .installed
        return SpeechModelStatus(status: installed ? .ready : .notDownloaded)
    }

    /// Installs the language's files unless they are there; `progress` gets fractions of 1.
    static func download(language: String?, progress: @escaping @Sendable (Double) -> Void)
        async throws
    {
        guard #available(iOS 26, *), let transcriber = await transcriber(language) else {
            throw SpeechError.unsupported
        }
        // Nil means there is nothing left to install.
        guard
            let request = try await AssetInventory.assetInstallationRequest(supporting: [
                transcriber
            ])
        else { return }
        let watch = request.progress.observe(\.fractionCompleted) { value, _ in
            progress(value.fractionCompleted)
        }
        defer { watch.invalidate() }
        try await request.downloadAndInstall()
    }

    static func transcribe(_ url: URL, language: String?) async throws -> Transcript {
        guard #available(iOS 26, *), let transcriber = await transcriber(language) else {
            throw SpeechError.unsupported
        }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let text = transcriber.results.reduce(into: "") { text, result in
            if result.isFinal { text += String(result.text.characters) }
        }
        if let end = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: end)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let heard = try await text
        let spoken = await transcriber.selectedLocales.first?.language.languageCode?.identifier
        return Transcript(
            text: heard.trimmingCharacters(in: .whitespacesAndNewlines), language: spoken)
    }

    /// The words as they are spoken, nil before iOS 26.
    static func live(language: String?) -> LiveWords? {
        guard #available(iOS 26, *) else { return nil }
        return LiveWords(appleSpeech: {
            guard let transcriber = await transcriber(language, live: true) else { throw SpeechError.unsupported }
            return transcriber
        })
    }

    /// The phone's own region when it speaks `language` (English in India stays Indian English),
    /// else Apple's region for that language.
    @available(iOS 26, *)
    private static func transcriber(_ language: String?, live: Bool = false) async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable else { return nil }
        var wanted = Locale.current
        if let language, wanted.language.languageCode?.identifier != language {
            wanted = Locale(identifier: language)
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            return nil
        }
        guard live else { return SpeechTranscriber(locale: locale, preset: .transcription) }
        return SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }
}

enum SpeechError: LocalizedError {
    case unsupported
    case unknownModel(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: return "Apple Speech can't transcribe this language on this iPhone"
        case .unknownModel(let id): return "\(id) does not run on this iPhone"
        }
    }
}
