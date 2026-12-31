// FilePath: apps/mobile/src-tauri/gen/apple/SimpleVoiceKeyboard/DictationController.swift
// The mic's side of the keyboard. An iPhone keyboard cannot record (MB-7), so it asks the Simple
// Voice app, which keeps a recording session in the background, through the App Group files in
// SvShared/Bridge.swift: requests go out, replies and the status come back, each announced by a
// Darwin notification. This class turns that exchange into the top bar's face and mic state.

import UIKit

@MainActor
protocol DictationHost: AnyObject {
    var hasFullAccess: Bool { get }
    /// The keyboard is on screen with its text field; until then nothing may ask iOS about either.
    var isFieldConnected: Bool { get }
    func showStatus(_ face: PillFace)
    func showMic(_ state: MicState)
    /// The "Full keyboard" switch from the app's latest status; `nil` counts as on.
    func useFullKeyboard(_ allowed: Bool?)
    /// Whether the keyboard may vibrate; asked only while it is on screen.
    func useHaptics(_ allowed: Bool)
    func playHaptic(_ moment: HapticMoment)
    func showLevels(_ levels: VoiceLevels)
    func insertDictation(_ text: String)
    /// Opens `url` in the app; `completion` says whether that worked.
    func openApp(_ url: URL, completion: @escaping (Bool) -> Void)
}

@MainActor
final class DictationController {
    private enum Phase: Equatable {
        case idle
        /// The app was asked to start a session; mic taps still work in case it never did.
        case opening
        case starting
        case recording(since: Date)
        case working(String)
        /// A message shown for a moment, then the status line returns.
        case notice(PillFace)
    }

    private weak var host: DictationHost?
    private let open: () -> Result<SharedFiles, StorageFault>
    private var storage: Result<SharedFiles, StorageFault>
    private var files: SharedFiles? { try? storage.get() }
    private var status: SharedStatus? {
        didSet {
            host?.useFullKeyboard(status?.fullKeyboard)
            guard let host, host.isFieldConnected else { return }
            host.useHaptics(Haptics.isAllowed(access: access, switchedOn: status?.keyboardHaptics))
        }
    }
    private var phase = Phase.idle
    /// The history row of the last dictation that failed to send, for Retry (MB-5).
    private var retryId: Int64?
    /// Or one that failed while another keyboard, or none, was open.
    private var unsentId: Int64? { retryId ?? status?.unsentId }
    private var lastRequestId: String?
    private var lastReply: KeyboardReply?
    private var timeout: Timer?
    private var clock: Timer?
    private var meter: Timer?
    /// Looks at the app while it records or writes down: one that iOS closed sends no word of it.
    private var watch: Timer?
    private var workingSince = Date.distantPast
    /// Looks again while the keyboard shows that it cannot reach the app.
    private var recheck: Timer?

    /// A running app answers in a fraction of a second; one that stays silent is gone.
    private static let startTimeout: TimeInterval = 2
    private static let noticeSeconds: TimeInterval = 2.5
    /// As long as the desktop pill shows a finished dictation.
    private static let doneSeconds: TimeInterval = 1.2
    private static let meterInterval: TimeInterval = 0.05
    private static let recheckInterval: TimeInterval = 1
    private static let watchInterval: TimeInterval = 2
    /// How often the clock and the live words are drawn again.
    private static let clockInterval: TimeInterval = 0.3
    /// A copied text is worth a word for this long.
    private static let copiedSeconds: TimeInterval = 600
    private static let defaultMaxSeconds = 300

    init(
        host: DictationHost,
        open: @escaping () -> Result<SharedFiles, StorageFault> = { SharedFiles.open() }
    ) {
        self.host = host
        self.open = open
        storage = open()
    }

    /// The keyboard is about to show: read the app's latest state, for the keyboard's size.
    func prepare() {
        // iOS keeps earlier keyboards around and may show one again: the one on screen listens.
        DarwinNote.observe(Bridge.Note.status) { [weak self] in self?.statusChanged() }
        DarwinNote.observe(Bridge.Note.reply) { [weak self] in self?.replyArrived() }
        connect()
    }

    /// The keyboard is showing: take a reply that arrived while it was away, or a recording that
    /// went on meanwhile, and draw the state.
    func appear() {
        markSeen()
        statusChanged()
        tellOfCopiedText()
        render()
    }

    /// Opens the shared storage afresh: Full Access may have changed since the last look.
    private func connect() {
        storage = open()
        status = files?.readStatus()
    }

    /// Lets the app's setup screen see that Full Access is on.
    private func markSeen() {
        if access == .open { files?.markKeyboardSeen() }
    }

    private var access: KeyboardAccess {
        .of(reportedOn: host?.hasFullAccess == true, storage: storage)
    }

    /// The recording goes on while the keyboard is closed or another app is open: the keyboard that
    /// shows next takes it over, and the card on the lock screen stops it (MB-7).
    func disappear() {
        stopRechecking()
        switch phase {
        case .starting, .recording: setPhase(.idle)
        default: break
        }
    }

    private func takeOverRecording() {
        guard phase == .idle, host?.isFieldConnected == true, let status, status.sessionIsLive(),
            let recording = status.recording
        else { return }
        lastRequestId = recording.requestId
        setPhase(.recording(since: Date(timeIntervalSince1970: recording.startedAt / 1000)))
    }

    /// A text no keyboard was there to take is on the clipboard (D-15): say so once.
    private func tellOfCopiedText() {
        guard phase == .idle, let copiedAt = status?.copiedAt, copiedAt > Self.copiedSeen else { return }
        Self.copiedSeen = copiedAt
        guard Date().timeIntervalSince1970 - copiedAt / 1000 < Self.copiedSeconds else { return }
        notice(.quiet("Last dictation copied · paste it"))
    }

    private static var copiedSeen: Double {
        get { UserDefaults.standard.double(forKey: "copiedSeen") }
        set { UserDefaults.standard.set(newValue, forKey: "copiedSeen") }
    }

    func micTapped() {
        switch phase {
        case .recording:
            stop()
            return
        case .starting, .working:
            return
        case .idle, .opening, .notice:
            break
        }
        // Access, the key or the session may have changed since the bar last did.
        connect()
        guard let host, access == .open else {
            setPhase(.idle)
            return
        }
        guard let status, !status.needsKey else {
            if let url = Bridge.settingsURL { host.openApp(url) { _ in } }
            return
        }
        retryId = nil
        guard status.sessionIsLive() else {
            openSession()
            return
        }
        send(.start)
        setPhase(.starting)
        timeout = timer(after: Self.startTimeout) { controller in
            guard controller.phase == .starting else { return }
            // The app must not record for this tap once it is open: the user is not back yet.
            controller.send(.cancel)
            controller.openSession()
        }
    }

    /// The cancel key: the app stops the recording and discards it, so nothing is sent or typed.
    /// A recording already stopped is on its way and cannot be called back.
    func cancelTapped() {
        switch phase {
        case .starting, .recording:
            send(.cancel)
            notice(.quiet("Cancelled"))
        case .idle, .opening, .working, .notice:
            break
        }
    }

    /// After a failed upload the status reads "Not sent · tap to retry"; this is that tap.
    func statusTapped() {
        guard let id = unsentId, let files else { return }
        switch phase {
        case .idle, .notice, .opening:
            break
        case .starting, .recording, .working:
            return
        }
        status = files.readStatus()
        guard status?.sessionIsLive() == true else {
            // The retry needs the app; start a session and keep the retry for the next tap.
            openSession()
            return
        }
        retryId = nil
        send(.retry, historyId: id)
        setPhase(.working("Retrying"))
    }

    private func openSession() {
        guard let host, let url = Bridge.sessionURL else { return }
        send(.startSession)
        setPhase(.opening)
        host.openApp(url) { [weak self] opened in
            guard let self, !opened, self.phase == .opening else { return }
            self.notice(.error("Open Simple Voice to start dictating"))
        }
    }

    private func stop() {
        send(.stop)
        setPhase(.working("Transcribing"))
    }

    private func send(_ kind: RequestKind, historyId: Int64? = nil) {
        let request = KeyboardRequest(kind: kind, historyId: historyId)
        lastRequestId = request.id
        files?.enqueue(request)
    }

    private func statusChanged() {
        status = files?.readStatus()
        // A reply is written before the status that follows it.
        replyArrived()
        let live = status?.sessionIsLive() == true
        switch phase {
        case .opening where live:
            setPhase(.idle)
        case .starting:
            if !live { setPhase(.idle) }
        case .recording, .working:
            if !live {
                // The user turned the session off, or iOS closed the app: nothing records any more.
                // The app finds what was said when it opens.
                let closed = status?.session != nil
                if closed { notice(.error("Simple Voice closed · tap the mic")) } else { setPhase(.idle) }
            } else if isOutdated {
                break
            } else if isForgotten {
                setPhase(.idle)
            } else if case .recording = phase, status?.recording == nil {
                // Stopped from the lock screen, or by a call: its text is on the way.
                setPhase(.working("Transcribing"))
            }
        default:
            takeOverRecording()
            render()
        }
    }

    /// The status is from before the app started on what this keyboard shows, so it says nothing about it.
    private var isOutdated: Bool {
        guard let status else { return true }
        let written = status.updatedAt / 1000
        switch phase {
        case .recording(let since): return written < since.timeIntervalSince1970
        case .working: return written < workingSince.timeIntervalSince1970 + Self.startTimeout
        default: return false
        }
    }

    /// The app runs but does nothing for this keyboard: it was closed and opened again meanwhile.
    private var isForgotten: Bool { status?.recording == nil && status?.working != true }

    private func replyArrived() {
        guard host?.isFieldConnected == true, let files, let reply = files.readReply(),
            reply.requestId == lastRequestId, reply != lastReply
        else { return }
        lastReply = reply
        switch reply.kind {
        case .recording:
            guard phase == .starting else { return }
            setPhase(.recording(since: Date(timeIntervalSince1970: reply.at / 1000)))
        case .text:
            let text = reply.text ?? ""
            notice(
                .done(text.trimmingCharacters(in: .whitespacesAndNewlines)), for: Self.doneSeconds)
            host?.insertDictation(text)
            // The ack tells the app the text landed; without it the app copies it instead (D-15).
            send(.ack, historyId: reply.historyId)
        case .noSpeech:
            notice(.quiet("No speech detected"))
        case .failed:
            if let id = reply.historyId {
                retryId = id
                setPhase(.idle)
                host?.playHaptic(.failure)
            } else {
                notice(.error(reply.message ?? "Dictation failed"))
            }
        case .error:
            notice(.error(reply.message ?? "Dictation failed"))
        case .openApp:
            if phase == .starting { openSession() }
        }
    }

    private func notice(_ face: PillFace, for seconds: TimeInterval? = nil) {
        setPhase(.notice(face))
        timeout = timer(after: seconds ?? Self.noticeSeconds) { controller in
            if case .notice = controller.phase { controller.setPhase(.idle) }
        }
    }

    private func setPhase(_ next: Phase) {
        timeout?.invalidate()
        timeout = nil
        let wasRecording: Bool
        if case .recording = phase { wasRecording = true } else { wasRecording = false }
        feel(from: phase, to: next)
        phase = next
        follow(next)
        if case .recording = next {
            if !wasRecording { startMeters() }
        } else if wasRecording {
            clock?.invalidate()
            meter?.invalidate()
            clock = nil
            meter = nil
        }
        render()
    }

    /// A recording taken over from another keyboard did not start here, and one that goes on after
    /// this keyboard closes did not stop, so neither is felt.
    private func feel(from last: Phase, to next: Phase) {
        guard let host, host.isFieldConnected else { return }
        switch (last, next) {
        case (_, .notice(.error)): host.playHaptic(.failure)
        case (.starting, .recording): host.playHaptic(.recordingStarted)
        case (.recording, .recording): break
        case (.recording, _): host.playHaptic(.recordingStopped)
        default: break
        }
    }

    private func follow(_ next: Phase) {
        watch?.invalidate()
        watch = nil
        switch next {
        case .working: workingSince = Date()
        case .recording: break
        default: return
        }
        watch = timer(after: Self.watchInterval, repeats: true) { controller in controller.statusChanged() }
    }

    private func startMeters() {
        clock = timer(after: Self.clockInterval, repeats: true) { controller in controller.render() }
        meter = timer(after: Self.meterInterval, repeats: true) { controller in
            guard let files = controller.files else { return }
            controller.host?.showLevels(files.levels)
        }
    }

    /// A main-run-loop timer that holds the controller weakly. Its callback runs on the main thread,
    /// which `assumeIsolated` states for the compiler.
    private func timer(
        after interval: TimeInterval,
        repeats: Bool = false,
        _ action: @escaping @MainActor @Sendable (DictationController) -> Void
    ) -> Timer {
        Timer.scheduledTimer(withTimeInterval: interval, repeats: repeats) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
    }

    private func render() {
        guard let host, host.isFieldConnected else { return }
        switch phase {
        case .idle:
            renderIdle(host)
        case .opening:
            host.showStatus(.quiet("Opening Simple Voice"))
            host.showMic(.idle)
        case .starting:
            host.showStatus(.starting)
            host.showMic(.busy)
        case .recording(let since):
            let seconds = max(Int(Date().timeIntervalSince(since)), 0)
            // The watchdog stops and transcribes a recording left running (D-13).
            if seconds >= maxSeconds {
                stop()
                return
            }
            host.showStatus(.recording(seconds: seconds, words: files?.liveWords ?? ""))
            host.showMic(.recording)
        case .working(let word):
            host.showStatus(.working(word))
            host.showMic(.busy)
        case .notice(let face):
            host.showStatus(face)
            host.showMic(idleMic)
        }
    }

    private func renderIdle(_ host: DictationHost) {
        if let message = access.message {
            host.showStatus(.blocked(message))
            host.showMic(.disabled)
            startRechecking()
            return
        }
        stopRechecking()
        if unsentId != nil {
            host.showStatus(.retry("Not sent · tap to retry"))
        } else if let status {
            host.showStatus(status.ready ? .ready(status.line) : .blocked(status.line))
        } else {
            // Reading the keychain group while the app writes to the App Group finds nothing.
            let code = files?.groupFault.map { " · code \($0.code)" } ?? ""
            host.showStatus(.blocked("Open Simple Voice to set it up\(code)"))
        }
        host.showMic(idleMic)
    }

    private func startRechecking() {
        guard recheck == nil else { return }
        recheck = timer(after: Self.recheckInterval, repeats: true) { controller in
            controller.connect()
            guard controller.access == .open else {
                controller.render()
                return
            }
            controller.stopRechecking()
            controller.markSeen()
            controller.render()
        }
    }

    private func stopRechecking() {
        recheck?.invalidate()
        recheck = nil
    }

    private var idleMic: MicState {
        guard access == .open, let status, status.ready, !status.needsKey
        else { return .disabled }
        return .idle
    }

    private var maxSeconds: Int {
        guard let seconds = status?.maxSeconds, seconds > 0 else { return Self.defaultMaxSeconds }
        return seconds
    }
}
