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
                DynamicIslandExpandedRegion(.leading) {
                    MicMark(face: context.face).font(.title3)
                }
                DynamicIslandExpandedRegion(.center) {
                    CardText(face: context.face)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if case .recording = context.face { StopButton() }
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
        HStack(spacing: 12) {
            MicMark(face: face).font(.title3)
            CardText(face: face)
            Spacer(minLength: 8)
            if case .recording = face { StopButton() }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .activityBackgroundTint(Signal.of(scheme).panel)
        .activitySystemActionForegroundColor(Signal.of(scheme).text)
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

/// Counts up from the start of the recording.
private struct Clock: View {
    let since: Date

    var body: some View {
        Text(timerInterval: since ... since.addingTimeInterval(3600), countsDown: false).monospacedDigit()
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

/// Signal tokens (src/styles/tokens.css). The Dynamic Island is always dark.
private struct Signal {
    /// `--panel`
    let panel: Color
    /// Light `--surface-hover`, dark `--border-strong`, like the keyboard's function keys.
    let control: Color
    let text: Color
    let muted: Color
    let accent: Color

    static func of(_ scheme: ColorScheme) -> Signal { scheme == .dark ? dark : light }

    private static let light = Signal(
        panel: rgb(0xFFFFFF), control: rgb(0xEBEBED), text: rgb(0x151518), muted: rgb(0x62626B), accent: rgb(0xF0521A)
    )

    private static let dark = Signal(
        panel: rgb(0x1A1A1D), control: rgb(0x3A3A41), text: rgb(0xEDEDF0), muted: rgb(0xA2A2AB), accent: rgb(0xFF6A2E)
    )

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
