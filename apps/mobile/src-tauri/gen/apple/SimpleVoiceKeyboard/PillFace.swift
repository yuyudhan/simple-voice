// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/PillFace.swift
// What the top bar's pill says and how it looks: the desktop pill's states, plus the lines a phone
// keyboard needs before the first word (which model is ready, or what blocks it).

import UIKit

enum PillFace: Equatable {
    /// Which model a dictation would use.
    case ready(String)
    /// What to do before a dictation can start.
    case blocked(String)
    /// The last dictation was not sent; a tap on the line sends it again.
    case retry(String)
    /// A passing word that is neither good nor bad, e.g. "Cancelled".
    case quiet(String)
    /// The app was asked to record and has not answered yet.
    case starting
    /// `words`: the end of what was said so far, where the voice can tell (LT-1).
    case recording(seconds: Int, words: String = "")
    /// The text is being made; the word says what is happening.
    case working(String)
    /// The text that was typed.
    case done(String)
    case error(String)

    /// The line in the pill, or `nil` where the bars show instead.
    var line: String? {
        switch self {
        case .ready(let line), .blocked(let line), .retry(let line), .quiet(let line), .done(let line), .error(let line):
            return line
        case .recording(_, let words):
            return words.isEmpty ? nil : words
        case .starting, .working:
            return nil
        }
    }

    /// The mono readout after the bars.
    var readout: String? {
        switch self {
        case .recording(let seconds, _): return RecordingMotion.clock(seconds)
        case .working(let word): return word.uppercased()
        default: return nil
        }
    }

    var spoken: String {
        switch self {
        case .starting: return "Starting"
        case .recording(let seconds, _): return "Recording · " + RecordingMotion.clock(seconds)
        case .working(let word): return word
        case .done: return "Done"
        default: return line ?? ""
        }
    }

    /// Suggestions and notices wait until these are over.
    var isPinned: Bool {
        switch self {
        case .starting, .recording, .working, .retry, .quiet: return true
        case .ready, .blocked, .done, .error: return false
        }
    }

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    /// Whether `other` differs only in its words or its clock, so the light and bars go on as they are.
    func isSameState(as other: PillFace?) -> Bool {
        switch (self, other) {
        case (.ready, .ready), (.blocked, .blocked), (.retry, .retry), (.quiet, .quiet), (.starting, .starting),
            (.recording, .recording), (.working, .working), (.done, .done), (.error, .error):
            return true
        default:
            return false
        }
    }

    // MARK: The light

    /// The light's symbol; without one it is a plain dot.
    var symbol: String? {
        switch self {
        case .starting, .working: return "mic"
        case .done: return "checkmark"
        case .blocked, .error: return "exclamationmark.triangle"
        case .retry: return "arrow.clockwise"
        case .ready, .quiet, .recording: return nil
        }
    }

    /// The desktop pill's: a thin tick is lost at this size.
    var symbolWeight: UIImage.SymbolWeight {
        if case .done = self { return .heavy }
        return .semibold
    }

    func tint(_ palette: Palette) -> UIColor {
        switch self {
        case .ready, .done: return palette.success
        case .blocked, .error: return palette.danger
        case .retry: return palette.warning
        case .recording: return palette.accent
        case .quiet, .starting, .working: return palette.muted
        }
    }

    /// The disc behind the light: tinted for a result, neutral otherwise.
    func well(_ palette: Palette) -> UIColor {
        switch self {
        case .done, .blocked, .error, .retry: return tint(palette).withAlphaComponent(0.16)
        case .ready, .quiet, .starting, .recording, .working: return palette.text.withAlphaComponent(0.06)
        }
    }

    func lineColour(_ palette: Palette) -> UIColor {
        switch self {
        case .done, .recording: return palette.text
        case .error: return palette.danger
        default: return palette.muted
        }
    }
}
