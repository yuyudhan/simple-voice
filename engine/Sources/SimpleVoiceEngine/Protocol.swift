// FilePath: engine/Sources/SimpleVoiceEngine/Protocol.swift
// JSON-lines wire format shared with the Rust `sv-engine` crate (docs/internal/architecture.md § 6).

import Foundation

let engineVersion = "0.1.0"

// MARK: - Requests

struct Request: Sendable {
    let id: Int64
    let cmd: String
    let body: Data

    func params<T: Decodable>(_ type: T.Type) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: body)
        } catch DecodingError.keyNotFound(let key, _) {
            throw EngineError("\(cmd): missing parameter `\(key.stringValue)`")
        } catch DecodingError.typeMismatch(_, let context) {
            throw EngineError("\(cmd): wrong type for `\(Self.path(context))`")
        } catch DecodingError.valueNotFound(_, let context) {
            throw EngineError("\(cmd): null value for `\(Self.path(context))`")
        } catch {
            throw EngineError("\(cmd): invalid parameters (\(describe(error)))")
        }
    }

    private static func path(_ context: DecodingError.Context) -> String {
        context.codingPath.map(\.stringValue).joined(separator: ".")
    }
}

/// Only the routing fields; each command decodes its own parameters from the same line.
struct RequestEnvelope: Decodable {
    let id: Int64?
    let cmd: String?
}

struct ModelParams: Decodable {
    let model: String
    let language: String?
}

struct TranscribeParams: Decodable {
    let model: String
    let wavPath: String
    /// Pins recognition to one language.
    let language: String?
    /// Languages Whisper and TinyASR may pick from when `language` is absent (ISO 639-1 codes).
    let languages: [String]?
    /// Whisper conditioning prompt (language lead, product name, personal dictionary, packs).
    let prompt: String?
    /// Personal dictionary terms Parakeet TDT checks the audio for (see `VocabularyBoost.swift`)
    /// and TinyASR leans towards while decoding.
    let vocabulary: [String]?
    /// Adds timed `segments` to the result (meetings, long recordings).
    let timestamps: Bool?
}

struct KindParams: Decodable {
    let kind: String
}

/// `device` is the UID `mute_output` returned; `volume` is set when it muted by volume.
struct UnmuteOutputParams: Decodable {
    let device: String
    let volume: Float32?
}

struct WatchEditsParams: Decodable, Sendable {
    let text: String
    let timeoutMs: Int
}

struct PolishShot: Decodable, Sendable {
    let user: String
    let assistant: String
}

struct PolishParams: Decodable, Sendable {
    /// `apple-intelligence` (the default) or a downloaded local language model.
    let model: String?
    let system: String
    let shots: [PolishShot]
    let user: String
}

/// `polish` with an explicit model and output budget: summaries, chat answers, translations.
struct GenerateParams: Decodable, Sendable {
    let model: String
    let system: String
    let shots: [PolishShot]?
    let user: String
    let maxTokens: Int?
    let temperature: Double?
}

/// `prepare_generate`: the instructions and examples a coming `generate` starts with.
struct PrepareParams: Decodable, Sendable {
    let model: String
    let system: String
    let shots: [PolishShot]?
}

struct CancelParams: Decodable {
    let target: Int64
}

enum PermissionKind: String, Sendable {
    case microphone
    case accessibility
    case speech
    /// System audio for meetings, captured through ScreenCaptureKit (Screen & System Audio Recording).
    case systemAudio = "system_audio"

    static func parse(_ raw: String) throws -> PermissionKind {
        guard let kind = PermissionKind(rawValue: raw) else {
            throw EngineError("unknown permission kind `\(raw)`")
        }
        return kind
    }
}

// MARK: - Results

typealias CommandResult = any Encodable & Sendable

struct VersionResult: Encodable, Sendable {
    let version: String
}

struct EmptyResult: Encodable, Sendable {}

struct DownloadResult: Encodable, Sendable {
    let status = ModelAvailability.ready
}

enum PermissionState: String, Encodable, Sendable {
    case granted
    case denied
    case notDetermined = "not_determined"
    case restricted
}

struct PermissionsResult: Encodable, Sendable {
    let microphone: PermissionState
    let accessibility: PermissionState
    let speech: PermissionState
    let systemAudio: PermissionState
}

struct FrontmostAppResult: Encodable, Sendable {
    let name: String?
    let bundleId: String?
}

/// `text` is absent when nothing is selected.
struct SelectedTextResult: Encodable, Sendable {
    let text: String?
}

/// `text` is the pasted span as it read when the watch ended; when it could not be read at all,
/// `text` is absent and `reason` says why.
struct EditWatchResult: Encodable, Sendable {
    let text: String?
    let reason: String?
}

/// The default output device as `mute_output` found it. `volume` is set when the device has no
/// mute control and was silenced by turning its volume to zero: the volume to put back.
struct MuteOutputResult: Encodable, Sendable {
    let device: String
    let wasMuted: Bool
    let volume: Float32?
}

/// `unmuted` is false when the device is gone.
struct UnmuteOutputResult: Encodable, Sendable {
    let unmuted: Bool
}

struct PolishResult: Encodable, Sendable {
    let text: String
    let finished: Bool
}

struct CancelResult: Encodable, Sendable {
    /// False when no request with that id was running any more.
    let cancelled: Bool
}

// MARK: - Output

private struct SuccessLine: Encodable {
    let id: Int64
    let ok = true
    let result: CommandResult

    enum CodingKeys: String, CodingKey {
        case id
        case ok
        case result
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ok, forKey: .ok)
        try container.encode(result, forKey: .result)
    }
}

private struct FailureLine: Encodable {
    let id: Int64
    let ok = false
    let error: String
}

private struct ProgressLine: Encodable {
    let id: Int64
    let event = "progress"
    let fraction: Double
    let message: String
}

/// Unsolicited, so it carries no request id.
private struct FnKeyLine: Encodable {
    let event = "fn_key"
    let action: FnKeyAction
}

/// Serializes every stdout line so concurrent requests never interleave bytes.
actor Output {
    private let handle: FileHandle
    private let encoder: JSONEncoder

    init(handle: FileHandle) {
        self.handle = handle
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        self.encoder = encoder
    }

    func success(id: Int64, result: CommandResult) {
        emit(SuccessLine(id: id, result: result))
    }

    func failure(id: Int64, message: String) {
        emit(FailureLine(id: id, error: message))
    }

    func progress(id: Int64, fraction: Double, message: String) {
        emit(ProgressLine(id: id, fraction: min(max(fraction, 0), 1), message: message))
    }

    func fnKey(_ action: FnKeyAction) {
        emit(FnKeyLine(action: action))
    }

    /// An unsolicited line (no request id) whose type carries its own `event` field.
    func event(_ line: some Encodable & Sendable) {
        emit(line)
    }

    private func emit(_ line: some Encodable) {
        do {
            var data = try encoder.encode(line)
            data.append(0x0A)
            // A single write per line; FileHandle is unbuffered, so this is also the flush.
            try handle.write(contentsOf: data)
        } catch {
            Log.error("failed to write response: \(describe(error))")
        }
    }
}
