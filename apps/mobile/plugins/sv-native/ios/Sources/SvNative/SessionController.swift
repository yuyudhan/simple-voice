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
    private lazy var ready = ReadySession(microphone: recorder)
    /// The length the open session was given, to follow a change in Settings.
    private var minutesGiven: Int?
    /// The keyboard opened the app this time, so the user wants to go back.
    private var openedByKeyboard = false
    /// The keyboard asked for a session while the app was still coming to the foreground.
    private var sessionWanted = false
    private var recordingRequest: String?
    private var recordingSince: Date?
    private lazy var caption = LiveCaption(speech: speech, files: files)
    /// Since when a finished recording waits for its text.
    private var deliveringSince: Date?
    private var deliveringSeconds: TimeInterval = 0
    /// The last dictation that was not written down, until it is or the user goes on without it.
    private lazy var unsentId = files?.readStatus()?.unsentId
    private var copiedAt: Date?
    /// Keeps the app running for the moments it has no microphone.
    private var awake = UIBackgroundTaskIdentifier.invalid
    private var heartbeat: Timer?
    private var meter: Timer?
    /// Text replies waiting for the keyboard's `ack`, by history id.
    private var unacknowledged: [Int64: Timer] = [:]

    private static let heartbeatSeconds: TimeInterval = 5
    private static let ackSeconds: TimeInterval = 2
    private static let meterSeconds: TimeInterval = 0.05
    private static let defaultMaxSeconds = 300
    private static let defaultMinutes = 15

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
        center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // A session whose time ran out while the app was suspended ends before anything uses it.
            self.settle()
            self.handleRequests()
            if self.sessionWanted { self.startSession() }
        }
        let background = UIApplication.didEnterBackgroundNotification
        center.addObserver(forName: background, object: nil, queue: .main) { [weak self] _ in
            self?.openedByKeyboard = false
        }
        center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [speech] _ in
            Task { await speech.release() }
        }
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
        recorder.onSound = { [caption] in caption.hear($0) }
        recoverRecordings()
        restoreSession()
        refreshStatus()
        // Also takes down a card an earlier run left behind.
        publish()
        handleRequests()
    }

    /// iOS may have closed the app while it recorded or wrote a dictation down.
    private func recoverRecordings() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        core.ask(.recover(audioDir: Recorder.directory.path, startedMs: now), as: Int64?.self) { [weak self] left in
            guard let self, let left = left ?? nil else { return }
            self.unsentId = left
            self.publish()
        }
    }

    /// iOS closed the app, or it was updated, before its session was over.
    private func restoreSession() {
        guard AVAudioApplication.shared.recordPermission == .granted,
            let left = files?.takeSession()
        else { return }
        ready.restore(until: Date(timeIntervalSince1970: left.endsAt / 1000))
        guard ready.isOpen else { return }
        startHeartbeat()
        settle()
    }

    /// iOS takes the microphone for a call or Siri, when another app records, and when its audio
    /// service restarts. The session waits and takes it back.
    private func observeMicrophone(_ center: NotificationCenter) {
        let interruption = AVAudioSession.interruptionNotification
        center.addObserver(forName: interruption, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            switch raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) {
            case .began: self?.microphoneLost()
            case .ended: self?.tryMicrophone()
            default: break
            }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) {
            [weak self] _ in
            guard let self, self.ready.isOpen, !self.ready.isCut else { return }
            do {
                try self.ready.ensureMicrophone()
            } catch {
                self.microphoneLost()
            }
        }
        let lost = AVAudioSession.mediaServicesWereLostNotification
        center.addObserver(forName: lost, object: nil, queue: .main) { [weak self] _ in
            self?.recorder.serviceLost()
            self?.microphoneLost()
        }
        let reset = AVAudioSession.mediaServicesWereResetNotification
        center.addObserver(forName: reset, object: nil, queue: .main) { [weak self] _ in
            self?.recorder.serviceReturned()
            self?.microphoneLost()
            self?.tryMicrophone()
        }
    }

    /// What was said until now is kept and written down. Without the microphone iOS suspends the app
    /// within seconds, so a background task gives the text and the next tries their time.
    private func microphoneLost() {
        guard ready.isOpen else { return }
        ready.lost()
        if awake == .invalid {
            awake = UIApplication.shared.beginBackgroundTask(withName: "Wait for the microphone") {
                [weak self] in self?.endAwake()
            }
        }
        if let recordingRequest { finishRecording(for: recordingRequest) }
        publish()
    }

    /// Takes the microphone back if iOS lets go of it; else the next heartbeat tries again.
    private func tryMicrophone() {
        guard ready.isCut, (try? ready.ensureMicrophone()) != nil else { return }
        notice = nil
        endAwake()
        publish()
    }

    private func endAwake() {
        guard awake != .invalid else { return }
        UIApplication.shared.endBackgroundTask(awake)
        awake = .invalid
    }

    /// Asks Rust for the status line, then rewrites the status file.
    func refreshStatus() {
        core.ask(.status, as: NativeStatus.self) { [weak self] status in
            guard let self else { return }
            if let status { self.status = status }
            if let given = self.minutesGiven, given != self.minutes { self.extendSession() }
            self.publish()
        }
    }

    // MARK: Keyboard requests

    private func handleRequests() {
        guard let files else { return }
        for request in files.takeRequests() {
            switch request.kind {
            case .startSession:
                openedByKeyboard = true
                startSession()
            case .start: startRecording(request)
            case .stop: stopRecording(request)
            case .cancel: cancelRecording()
            case .retry: retry(request)
            case .ack:
                if let id = request.historyId {
                    unacknowledged.removeValue(forKey: id)?.invalidate()
                }
            }
        }
    }

    private func startSession() {
        if (try? ready.ensureMicrophone()) != nil {
            notice = nil
            extendSession()
            return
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
            try ready.open(until: sessionEnd)
        } catch {
            notice = Recorder.isTaken(error) ? Recorder.takenMessage : error.localizedDescription
            publish()
            return
        }
        notice = nil
        prepareModel()
        extendSession()
        startHeartbeat()
    }

    private func startHeartbeat() {
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: Self.heartbeatSeconds, repeats: true) {
            [weak self] _ in
            self?.settle()
        }
    }

    /// Again at every recording: a memory warning or another choice may have freed the model.
    private func prepareModel() {
        Task { [speech] in await speech.prepare() }
    }

    private func startRecording(_ request: KeyboardRequest) {
        do {
            try ready.ensureMicrophone()
        } catch {
            // During a call the open app gets no microphone either.
            if Recorder.isTaken(error) {
                reply(request.id, .error, message: Recorder.takenMessage)
            } else {
                reply(request.id, .openApp)
            }
            return
        }
        // A keyboard that lost sight of a recording asks for another: both are kept.
        if let recordingRequest { finishRecording(for: recordingRequest) }
        unsentId = nil
        let name = "session-\(Int64(Date().timeIntervalSince1970 * 1000)).wav"
        do {
            try recorder.begin(to: Recorder.directory.appendingPathComponent(name))
        } catch {
            reply(request.id, .error, message: error.localizedDescription)
            return
        }
        prepareModel()
        caption.begin(model: status?.liveModel)
        recordingRequest = request.id
        recordingSince = Date()
        extendSession()
        meter?.invalidate()
        var shared = VoiceLevels()
        files?.levels = shared
        meter = Timer.scheduledTimer(withTimeInterval: Self.meterSeconds, repeats: true) {
            [weak self] _ in
            guard let self else { return }
            // What was said until the storage filled up is still written down.
            if self.recorder.isFull { return self.finishRecording(for: request.id) }
            self.caption.share()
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
        defer { publish() }
        guard let recording = endRecording() else {
            reply(requestId, .error, message: "Nothing was recording")
            return
        }
        deliveringSince = Date()
        deliveringSeconds = TimeInterval(recording.durationMs) / 1000
        let ask = NativeAsk.dictate(wavPath: recording.url.path, durationMs: recording.durationMs)
        core.ask(ask, as: Dictation.self) { [weak self] answer in
            self?.deliver(answer, to: requestId)
        }
    }

    private func cancelRecording() {
        guard recordingRequest != nil else { return }
        recorder.discard()
        _ = endRecording()
        settle()
    }

    private func retry(_ request: KeyboardRequest) {
        guard let id = request.historyId else { return }
        unsentId = nil
        deliveringSince = Date()
        // Its length is not known here; the longest recording is.
        deliveringSeconds = TimeInterval(status?.maxSeconds ?? Self.defaultMaxSeconds)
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
        caption.end()
        return recorder.finish()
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
            unsentId = answer.id
            reply(requestId, .failed, historyId: answer.id, message: answer.message)
        }
    }

    /// No `ack` means no keyboard took the text (the field closed): copy it instead (D-15).
    private func awaitAck(text: String, historyId: Int64) {
        unacknowledged[historyId]?.invalidate()
        unacknowledged[historyId] = Timer.scheduledTimer(
            withTimeInterval: Self.ackSeconds, repeats: false
        ) { [weak self] _ in
            guard let self else { return }
            self.unacknowledged.removeValue(forKey: historyId)
            UIPasteboard.general.string = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.copiedAt = Date()
            self.publish()
            if historyId > 0 {
                self.core.ask(.notInserted(historyId: historyId), as: Bool.self) { _ in }
            }
            self.settle()
        }
    }

    private func reply(
        _ requestId: String, _ kind: ReplyKind, text: String? = nil, historyId: Int64? = nil,
        message: String? = nil
    ) {
        files?.writeReply(
            KeyboardReply(
                requestId: requestId, kind: kind, text: text, historyId: historyId, message: message
            ))
    }

    // MARK: Session

    private var minutes: Int { status?.sessionMinutes ?? Self.defaultMinutes }

    private var sessionEnd: Date { ReadySession.end(minutes: minutes) }

    private func extendSession() {
        ready.extend(until: sessionEnd)
        minutesGiven = minutes
        publish()
    }

    /// For the app's screens.
    var report: ReadyReport {
        ReadyReport(
            until: ready.isCut ? nil : ready.endsAt.map { $0.timeIntervalSince1970 * 1000 },
            untilStopped: ready.endsAt == ReadySession.untilStopped,
            openedByKeyboard: openedByKeyboard,
            problem: notice
        )
    }

    /// Ends the session, or a recording nobody stopped, when SessionRules says so.
    private func settle() {
        guard let endsAt = ready.endsAt else { return }
        // A text the keyboard has not taken yet still has to reach the clipboard.
        let waiting = deliveringSince ?? (unacknowledged.isEmpty ? nil : Date())
        var moment = SessionMoment(
            endsAt: endsAt,
            recordingSince: recordingSince,
            deliveringSince: waiting,
            maxSeconds: status?.maxSeconds ?? Self.defaultMaxSeconds
        )
        moment.deliveringSeconds = deliveringSeconds
        switch moment.step() {
        case .keep:
            tryMicrophone()
            publish()
        case .finishRecording: if let recordingRequest { finishRecording(for: recordingRequest) }
        case .end: endSession()
        }
    }

    func endSession() {
        // What was said is still written down; if the app closes first, at its next start.
        if let recordingRequest { finishRecording(for: recordingRequest) }
        ready.close()
        endAwake()
        heartbeat?.invalidate()
        heartbeat = nil
        minutesGiven = nil
        deliveringSince = nil
        Task { [speech] in await speech.release() }
        publish()
    }

    /// Writes the status file and shows the card while something records.
    private func publish() {
        let now = Date()
        let line = notice ?? status?.line ?? "Starting Simple Voice…"
        let ms = { (date: Date) in date.timeIntervalSince1970 * 1000 }
        var shared = SharedStatus(
            line: line,
            ready: notice == nil && (status?.ready ?? false),
            needsKey: status?.needsKey ?? false,
            maxSeconds: status?.maxSeconds ?? Self.defaultMaxSeconds,
            session: ready.endsAt.map { SharedStatus.Session(endsAt: ms($0), aliveAt: ms(now)) },
            recording: recordingSince.map { SharedStatus.Recording(startedAt: ms($0), requestId: recordingRequest) },
            updatedAt: ms(now),
            fullKeyboard: status?.fullKeyboard
        )
        shared.keyboardHaptics = status?.keyboardHaptics
        shared.unsentId = unsentId
        shared.copiedAt = copiedAt.map(ms)
        shared.working = deliveringSince != nil
        files?.writeStatus(shared)
        card.show(recordingSince: recordingSince, now: now)
    }
}
