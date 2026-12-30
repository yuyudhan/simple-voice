// FilePath: engine/Sources/EngineCore/TinyAsrPack.swift
// The TinyASR files Simple Voice downloads and the decisions around them: which pack hears a
// language, which languages a dictation may be in, and how dictionary names and recognised words
// cross TinyASR's C API.

import Foundation

public struct TinyAsrPack: Sendable, Equatable {
    /// The gzip file, as published.
    public let file: String
    /// ISO 639-1 codes the pack recognises.
    public let languages: [String]

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    /// One recognised word and its times in seconds.
    public struct Word: Decodable, Sendable, Equatable {
        public let text: String
        public let start: Double
        public let end: Double

        public init(text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }

        /// The same word on a clock that starts `lead` seconds later.
        public func earlier(by lead: Double) -> Word {
            Word(text: text, start: max(0, start - lead), end: max(0, end - lead))
        }
    }

    /// Published packs beyond these are one entry here plus a checksum and their size.
    public static let all = [
        TinyAsrPack(file: "en-es-it-pt.tzf.gz", languages: ["en", "es", "it", "pt"]),
        TinyAsrPack(file: "hi-mr-ur.tzf.gz", languages: ["hi", "mr", "ur"]),
    ]
    /// Seconds of silence put before a recording, tried in turn until TinyASR writes something. It
    /// can return nothing at all for clear speech that starts with the recording, as push-to-talk
    /// speech does; a short lead brings most of it back but costs English accuracy when always on
    /// (docs/internal/development.md, "TinyASR").
    public static let leads: [Double] = [0, 0.3, 0.5]
    /// Silero VAD, which tells speech from silence for every pack.
    public static let speechDetector = "silero_vad.onnx.gz"
    /// tinylid, which picks the spoken language: a pack hears exactly one per recording.
    public static let languageDetector = "tinylid.bin.gz"

    /// SHA-256 of every file, as published at the revision the catalog pins.
    public static let checksums = [
        "en-es-it-pt.tzf.gz": "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20",
        "hi-mr-ur.tzf.gz": "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed",
        speechDetector: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
        languageDetector: "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
    ]
    public static let downloadBytes: Int64 = 69_862_280

    public static func hearing(_ language: String) -> TinyAsrPack? {
        all.first { $0.languages.contains(language) }
    }

    /// The languages a recording may be in: the pinned one, else those of `allowed` a pack hears,
    /// else (nothing asked for) every one. Throws when no pack hears what was asked for.
    public static func candidates(pinned: String?, allowed: [String]) throws -> [String] {
        let known = all.flatMap(\.languages)
        let asked = pinned.map { [$0] } ?? allowed
        guard !asked.isEmpty else { return known }
        let heard = asked.filter(known.contains)
        guard !heard.isEmpty else {
            throw Failure(
                description: "TinyASR cannot transcribe \(names(asked)); it knows \(names(known)). "
                    + "Choose another voice model in Settings → Transcription")
        }
        return heard
    }

    /// Dictionary names as the free text TinyASR takes them from. It reads neighbouring words as
    /// one name unless a sentence ends between them, so each name is its own sentence.
    public static func context(from vocabulary: [String]) -> String {
        vocabulary.map { $0 + "." }.joined(separator: " ")
    }

    /// The words of one `tinyasr_file_next` reply.
    public static func words(fromJSON json: String) throws -> [Word] {
        try JSONDecoder().decode([Word].self, from: Data(json.utf8))
    }

    private static func names(_ codes: [String]) -> String {
        let english = Locale(identifier: "en")
        return codes.map { english.localizedString(forLanguageCode: $0) ?? $0 }.joined(separator: ", ")
    }
}
