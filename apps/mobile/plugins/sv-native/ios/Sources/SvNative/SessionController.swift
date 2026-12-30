// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvNative/SessionController.swift
// The iPhone session (MB-7): the keyboard cannot use the microphone, so the app records for it.
// The first mic tap opens the app, which starts the session; the session keeps the microphone
// running in the background for the session length, and later taps never leave the keyboard.
// The keyboard and the app talk through App Group files and Darwin notifications (SvShared).
// Main thread only.

import AVFoundation
import Foundation
import Network
import SvShared
import UIKit

final class SessionController {
    let core: RustCore
    private let speech: SpeechModels
    private let files = try? SharedFiles.open().get()
    private let recorder = Recorder()
    private let screen: ActivityScreen
    private let card: RecordingCard
    private let network = NWPathMonitor()

    private(set) var online = true
    private var status: NativeStatus?
    /// Overrides the status line while the session cannot start (microphone refused).
    private var notice: String?
    private var endsAt: Date?
    /// The keyboard asked for a session while the app was still coming to the foreground.
    private var sessionWanted = false
    private var recordingRequest: String?
    private var recordingSince: Date?
    /// Since when a finished recording waits for its text.
    private var deliveringSince: Date?
    private var locked = false
    private var heartbeat: Timer?
    private var meter: Timer?
    /// Text replies waiting for the keyboard's `ack`, by history id.
    private var unacknowledged: [Int64: Timer] = [:]

    private static let heartbeatSeconds: TimeInterval = 5
    private static let ackSeconds: TimeInterval = 2
    private static let meterSeconds: TimeInterval = 0.05
    private static let defaultMaxSeconds = 300

    init(core: RustCore, speech: SpeechModels) {
        let screen = ActivityScreen()
        self.core = core
        self.speech = speech
        self.screen = screen
        card = RecordingCard(screen: screen)
    }

    func start() {
        DarwinNote.observe(Bridge.Note.request) { [weak self] in self?.handleRequests() }
        DarwinNote.observe(Bridge.Note.stopRecording) { [weak self] in
            guard let self, let request = self.recordingRequest else { return }
            self.finishRecording(for: request)
        }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.locked = false
            // A session whose time ran out while the app was suspended ends before anything uses it.
            self.settle()
            self.handleRequests()
            if self.sessionWanted { self.startSession() }
        }
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if raw == AVAudioSession.InterruptionType.began.rawValue { self?.endSession() }
        }
        center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [speech] _ in
            Task { await speech.release() }
        }
        observeLock(center)
        observeMicrophone(center)
        // iOS keeps the card of an app the user closes, so it goes before the app does.
        center.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.endSession()
            self.screen.waitForRemovals()
        }
        network.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let online = path.status == .satisfied
                guard online != self.online || self.status == nil else { return }
                self.online = online
                self.refreshStatus()
            }
        }
        network.start(queue: DispatchQueue(label: "dev.yuyudhan.simplevoice.network"))
        refreshStatus()
        // Also takes down a card an earlier run left behind.
        publish()
        handleRequests()
    }

    /// iOS says when a locked phone's files close, about 10 seconds after it locks. It says nothing on
    /// a phone without a passcode, where the session runs until its time is up.
    private func observeLock(_ center: NotificationCenter) {
        let closing = UIApplication.protectedDataWillBecomeUnavailableNotification
        center.addObserver(forName: closing, object: nil, queue: .main) { [weak self] _ in
            self?.locked = true
            self?.settle()
        }
        let open = UIApplication.protectedDataDidBecomeAvailableNotification
        center.addObserver(forName: open, object: nil, queue: .main) { [weak self] _ in
            self?.locked = false
        }
    }

    /// iOS stops the engine when another microphone takes over or its audio service restarts. Left
    /// alone, the app would be suspended with the session still open.
    private func observeMicrophone(_ center: NotificationCenter) {
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.endsAt != nil, !self.recorder.running else { return }
            do {
                try self.recorder.restart()
            } catch {
                self.endSession()
            }
        }
        let reset = AVAudioSession.mediaServicesWereResetNotification
        center.addObserver(forName: reset, object: nil, queue: .main) { [weak self] _ in
            self?.endSession()
        }
    }

    /// Asks Rust for the status line, then rewrites the status file.
    func refreshStatus() {
        core.ask(.status, as: NativeStatus.self) { [weak self] status in
            guard let self else { return }
            if let status { self.status = status }
            self.publish()
        }
    }

    // MARK: Keyboard requests

    private func handleRequests() {
        guard let files else { return }
        for request in files.takeRequests() {
            switch request.kind {
            case .startSession: startSession()
            case .start: startRecording(request)
            case .stop: stopRecording(request)
            case .cancel: cancelRecording()
            case .retry: retry(request)
            case .ack: if let id = request.historyId { unacknowledged.removeValue(forKey: id)?.invalidate() }
            }
        }
    }

    private func startSession() {
        if endsAt != nil {
            if recorder.running {
                extendSession()
                return
            }
            endSession()
        }
        // The engine may only start in the foreground. The keyboard posts its request just before
        // opening the app, so it usually arrives while the app is still in the background.
        guard UIApplication.shared.applicationState == .active else {
            sessionWanted = true
            return
        }
        sessionWanted = false
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async { self?.begin(granted: granted) }
        }
    }

    private func begin(granted: Bool) {
        guard granted else {
            notice = "Allow the microphone for Simple Voice in Settings"
            publish()
            return
        }
        do {
            try recorder.start()
        } catch {
            notice = error.localizedDescription
            publish()
            return
        }
        notice = nil
        prepareModel()
        extendSession()
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: Self.heartbeatSeconds, repeats: true) { [weak self] _ in
            self?.settle()
        }
    }

    /// Again at every recording: a memory warning or another choice may have freed the model.
    private func prepareModel() {
        Task { [speech] in await speech.prepare() }
    }

    private func startRecording(_ request: KeyboardRequest) {
        guard endsAt != nil, recorder.running else {
            reply(request.id, .error, message: "Open Simple Voice to start a session")
            return
        }
        if recordingRequest != nil { recorder.discard() }
        let name = "session-\(Int64(Date().timeIntervalSince1970 * 1000)).wav"
        do {
            try recorder.begin(to: Self.audioDirectory.appendingPathComponent(name))
        } catch {
            reply(request.id, .error, message: error.localizedDescription)
            return
        }
        prepareModel()
        recordingRequest = request.id
        recordingSince = Date()
        extendSession()
        meter?.invalidate()
        var shared = VoiceLevels()
        files?.levels = shared
        meter = Timer.scheduledTimer(withTimeInterval: Self.meterSeconds, repeats: true) { [weak self] _ in
            guard let self else { return }
            let levels = self.recorder.levels
            guard levels != shared else { return }
            shared = levels
            self.files?.levels = levels
        }
        reply(request.id, .recording)
    }

    private func stopRecording(_ request: KeyboardRequest) {
        finishRecording(for: request.id)
    }

    /// Turns the recording into text for `requestId`.
    private func finishRecording(for requestId: String) {
        guard let recording = endRecording() else {
            reply(requestId, .error, message: "Nothing was recording")
            return
        }
        deliveringSince = Date()
        let ask = NativeAsk.dictate(wavPath: recording.url.path, durationMs: recording.durationMs)
        core.ask(ask, as: Dictation.self) { [weak self] answer in self?.deliver(answer, to: requestId) }
    }

    private func cancelRecording() {
        guard recordingRequest != nil else { return }
        recorder.discard()
        _ = endRecording()
        settle()
    }

    private func retry(_ request: KeyboardRequest) {
        guard let id = request.historyId else { return }
        deliveringSince = Date()
        core.ask(.retry(historyId: id), as: Dictation.self) { [weak self] answer in
            self?.deliver(answer, to: request.id)
        }
    }

    // MARK: Results

    /// Stops writing; the file and its length, or nil when nothing was recording.
    private func endRecording() -> (url: URL, durationMs: Int64)? {
        meter?.invalidate()
        meter = nil
        recordingRequest = nil
        recordingSince = nil
        let recording = recorder.finish()
        publish()
        return recording
    }

    private func deliver(_ answer: Dictation?, to requestId: String) {
        deliveringSince = nil
        defer { settle() }
        guard let answer else {
            reply(requestId, .error, message: "Simple Voice could not read the result")
            return
        }
        switch answer.kind {
        case "text":
            let text = answer.text ?? ""
            reply(requestId, .text, text: text, historyId: answer.id)
            awaitAck(text: text, historyId: answer.id ?? 0)
        case "noSpeech":
            reply(requestId, .noSpeech)
        default:
            reply(requestId, .failed, historyId: answer.id, message: answer.message)
        }
    }

    /// No `ack` means no keyboard took the text (the field closed): copy it instead (D-15).
    private func awaitAck(text: String, historyId: Int64) {
        unacknowledged[historyId]?.invalidate()
        unacknowledged[historyId] = Timer.scheduledTimer(withTimeInterval: Self.ackSeconds, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.unacknowledged.removeValue(forKey: historyId)
            UIPasteboard.general.string = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if historyId > 0 {
                self.core.ask(.notInserted(historyId: historyId), as: Bool.self) { _ in }
            }
            self.settle()
        }
    }

    private func reply(_ requestId: String, _ kind: ReplyKind, text: String? = nil, historyId: Int64? = nil, message: String? = nil) {
        files?.writeReply(KeyboardReply(requestId: requestId, kind: kind, text: text, historyId: historyId, message: message))
    }

    // MARK: Session

    private func extendSession() {
        let minutes = TimeInterval(status?.sessionMinutes ?? 15)
        endsAt = Date().addingTimeInterval(minutes * 60)
        publish()
    }

    /// Ends the session, or a recording nobody stopped, when SessionRules says so.
    private func settle() {
        guard let endsAt else { return }
        // A text the keyboard has not taken yet still has to reach the clipboard.
        let waiting = deliveringSince ?? (unacknowledged.isEmpty ? nil : Date())
        let moment = SessionMoment(
            endsAt: endsAt,
            recordingSince: recordingSince,
            deliveringSince: waiting,
            maxSeconds: status?.maxSeconds ?? Self.defaultMaxSeconds,
            locked: locked
        )
        switch moment.step() {
        case .keep: publish()
        case .finishRecording: if let recordingRequest { finishRecording(for: recordingRequest) }
        case .end: endSession()
        }
    }

    func endSession() {
        if let request = recordingRequest {
            recorder.discard()
            _ = endRecording()
            reply(request, .sessionEnded)
        }
        recorder.stop()
        heartbeat?.invalidate()
        heartbeat = nil
        endsAt = nil
        deliveringSince = nil
        Task { [speech] in await speech.release() }
        publish()
    }

    /// Writes the status file and shows the card while something records.
    private func publish() {
        let now = Date()
        let line = notice ?? status?.line ?? "Starting Simple Voice…"
        let ms = { (date: Date) in date.timeIntervalSince1970 * 1000 }
        let shared = SharedStatus(
            line: line,
            ready: notice == nil && (status?.ready ?? false),
            needsKey: status?.needsKey ?? false,
            maxSeconds: status?.maxSeconds ?? Self.defaultMaxSeconds,
            session: endsAt.map { SharedStatus.Session(endsAt: ms($0), aliveAt: ms(now)) },
            recording: recordingSince.map { SharedStatus.Recording(startedAt: ms($0)) },
            updatedAt: ms(now),
            fullKeyboard: status?.fullKeyboard
        )
        files?.writeStatus(shared)
        card.show(recordingSince: recordingSince, now: now)
    }

    private static var audioDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        let base = support.first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("audio", isDirectory: true)
    }
}
