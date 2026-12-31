// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceWidget/SessionLiveActivity.swift
// The recording's Live Activity (MB-7): on the Lock Screen and in the Dynamic Island it says that
// Simple Voice records, for how long, and offers to stop. A card the app no longer updates says
// only that the recording has ended.

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SimpleVoiceWidgets: WidgetBundle {
    var body: some Widget {
        SessionLiveActivity()
    }
}

struct SessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { context in
            LockScreenCard(face: context.face)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    CardRow(face: context.face)
                }
            } compactLeading: {
                MicMark(face: context.face)
            } compactTrailing: {
                if case let .recording(since) = context.face {
                    Clock(since: since).font(.caption).frame(maxWidth: 40)
                }
            } minimal: {
                MicMark(face: context.face)
            }
        }
    }
}

extension ActivityViewContext where Attributes == SessionActivityAttributes {
    fileprivate var face: CardFace { CardFace.of(recordingSince: state.recordingSince, isStale: isStale) }
}

private struct LockScreenCard: View {
    @Environment(\.colorScheme) private var scheme
    let face: CardFace

    var body: some View {
        CardRow(face: face)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .activityBackgroundTint(Signal.of(scheme).panel)
            .activitySystemActionForegroundColor(Signal.of(scheme).text)
    }
}

private struct CardRow: View {
    let face: CardFace

    var body: some View {
        HStack(spacing: 12) {
            MicMark(face: face).font(.title3)
            CardText(face: face)
            Spacer(minLength: 8)
            if case .recording = face { StopButton() }
        }
    }
}

private struct MicMark: View {
    @Environment(\.colorScheme) private var scheme
    let face: CardFace

    var body: some View {
        if face == .over {
            Image(systemName: "mic.slash").foregroundStyle(Signal.of(scheme).muted)
        } else {
            Image(systemName: "mic.fill").foregroundStyle(Signal.of(scheme).accent)
        }
    }
}

/// "Recording" over the time spoken, or that it has ended.
private struct CardText: View {
    @Environment(\.colorScheme) private var scheme
    let face: CardFace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch face {
            case let .recording(since):
                Text("Recording").font(.subheadline.weight(.semibold)).foregroundStyle(Signal.of(scheme).text)
                Clock(since: since).font(.footnote).foregroundStyle(Signal.of(scheme).muted)
            case .over:
                Text("Recording ended").font(.subheadline).foregroundStyle(Signal.of(scheme).muted)
            }
        }
    }
}

/// Counts up from the start of the recording, in the readouts' mono figures.
private struct Clock: View {
    let since: Date

    var body: some View {
        Text(timerInterval: since ... since.addingTimeInterval(3600), countsDown: false).monospaced()
    }
}

private struct StopButton: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(intent: StopRecordingIntent()) {
            Image(systemName: "stop.fill")
                .font(.footnote)
                .foregroundStyle(Signal.of(scheme).text)
                .frame(width: 36, height: 36)
                .background(Signal.of(scheme).control, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop recording")
    }
}

/// Signal tokens (SvShared/SignalTokens.swift). The Dynamic Island is always dark.
private struct Signal {
    let panel: Color
    /// Light `--surface-hover`, dark `--border-strong`, like the keyboard's function keys.
    let control: Color
    let text: Color
    let muted: Color
    let accent: Color

    static func of(_ scheme: ColorScheme) -> Signal { scheme == .dark ? dark : light }

    private static let light = Signal(.light, control: \.surfaceHover)
    private static let dark = Signal(.dark, control: \.borderStrong)

    private init(_ tokens: SignalTokens, control: KeyPath<SignalTokens, UInt32>) {
        panel = Self.colour(tokens.panel)
        self.control = Self.colour(tokens[keyPath: control])
        text = Self.colour(tokens.text)
        muted = Self.colour(tokens.muted)
        accent = Self.colour(tokens.accent)
    }

    private static func colour(_ argb: UInt32) -> Color {
        func channel(_ shift: UInt32) -> Double { Double((argb >> shift) & 0xFF) / 255 }
        return Color(red: channel(16), green: channel(8), blue: channel(0), opacity: channel(24))
    }
}
