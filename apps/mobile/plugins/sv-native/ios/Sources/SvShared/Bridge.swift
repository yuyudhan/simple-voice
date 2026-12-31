// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/Bridge.swift
// What the iPhone keyboard and the app share (App Group, else keychain): a status the app
// keeps current, a queue of keyboard requests, the app's latest reply and the voice levels.
// Each side writes, then posts a Darwin notification so the other reads at once. Compiled into
// the sv-native plugin (module SvShared) and directly into the keyboard and widget targets.

import Foundation

public enum Bridge {
    public static let appGroup = "group.dev.yuyudhan.simplevoice.mobile"
    /// The keyboard opens the app with this scheme to start a session.
    public static let sessionURL = URL(string: "simplevoice://session")
    public static let settingsURL = URL(string: "simplevoice://settings")

    public enum Note {
        public static let request = "dev.yuyudhan.simplevoice.request"
        public static let reply = "dev.yuyudhan.simplevoice.reply"
        public static let status = "dev.yuyudhan.simplevoice.status"
        public static let stopRecording = "dev.yuyudhan.simplevoice.stopRecording"
    }

    /// A session whose heartbeat is older than this is gone (the app was closed or killed).
    public static let aliveWindow: TimeInterval = 15
}

/// What the keyboard's top bar shows, written by the app whenever it changes.
public struct SharedStatus: Codable, Equatable {
    public var line: String
    public var ready: Bool
    public var needsKey: Bool
    public var maxSeconds: Int
    public var session: Session?
    public var recording: Recording?
    public var updatedAt: Double
    /// The "Full keyboard" switch; `nil` in a status written before it existed.
    public var fullKeyboard: Bool?
    /// The "Haptic feedback" switch (MB-20); `nil` in a status written before it existed.
    public var keyboardHaptics: Bool?
    /// The history row of the last dictation that was not written down, for Retry (MB-5).
    public var unsentId: Int64?
    /// When a text went to the clipboard because no keyboard took it (D-15), in milliseconds.
    public var copiedAt: Double?
    /// The app is turning a recording into text; the reply follows.
    public var working: Bool?

    public struct Session: Codable, Equatable {
        /// Milliseconds since 1970.
        public var endsAt: Double
        public var aliveAt: Double

        public init(endsAt: Double, aliveAt: Double) {
            self.endsAt = endsAt
            self.aliveAt = aliveAt
        }
    }

    public struct Recording: Codable, Equatable {
        public var startedAt: Double
        /// The request it answers, so a keyboard opened again takes it over.
        public var requestId: String?

        public init(startedAt: Double, requestId: String? = nil) {
            self.startedAt = startedAt
            self.requestId = requestId
        }
    }

    public init(
        line: String, ready: Bool, needsKey: Bool, maxSeconds: Int, session: Session?,
        recording: Recording?, updatedAt: Double, fullKeyboard: Bool? = nil
    ) {
        self.line = line
        self.ready = ready
        self.needsKey = needsKey
        self.maxSeconds = maxSeconds
        self.session = session
        self.recording = recording
        self.updatedAt = updatedAt
        self.fullKeyboard = fullKeyboard
    }

    /// The app is running a session the keyboard can record through right now.
    public func sessionIsLive(now: Date = Date()) -> Bool {
        guard let session else { return false }
        let nowMs = now.timeIntervalSince1970 * 1000
        return session.endsAt > nowMs && nowMs - session.aliveAt < Bridge.aliveWindow * 1000
    }
}

public enum RequestKind: String, Codable {
    case startSession, start, stop, cancel, retry, ack
}

/// One keyboard request, queued as its own file so quick taps never overwrite each other.
public struct KeyboardRequest: Codable, Equatable {
    public var id: String
    public var kind: RequestKind
    public var historyId: Int64?
    public var at: Double

    public init(kind: RequestKind, historyId: Int64? = nil) {
        id = UUID().uuidString
        self.kind = kind
        self.historyId = historyId
        at = Date().timeIntervalSince1970 * 1000
    }
}

/// `openApp`: the app cannot record from where it is, so the keyboard has to open it.
public enum ReplyKind: String, Codable {
    case recording, text, noSpeech, failed, error, openApp
}

/// The app's answer to the latest request. `failed` carries the history row to retry.
public struct KeyboardReply: Codable, Equatable {
    public var requestId: String
    public var kind: ReplyKind
    public var text: String?
    public var historyId: Int64?
    public var message: String?
    public var at: Double

    public init(
        requestId: String, kind: ReplyKind, text: String? = nil, historyId: Int64? = nil,
        message: String? = nil
    ) {
        self.requestId = requestId
        self.kind = kind
        self.text = text
        self.historyId = historyId
        self.message = message
        at = Date().timeIntervalSince1970 * 1000
    }
}

/// The shared values (see SharedStore.swift). `open` fails with a code when neither the App Group
/// nor the shared keychain group is reachable; callers then report that instead of failing silently.
public final class SharedFiles {
    private let store: SharedStore
    /// Why the App Group was not used, when the values are in the keychain group instead.
    public let groupFault: StorageFault?

    private init(store: SharedStore, groupFault: StorageFault?) {
        self.store = store
        self.groupFault = groupFault
    }

    /// The App Group when it is provisioned, else the shared keychain group (free Apple IDs).
    public static func open() -> Result<SharedFiles, StorageFault> {
        open(group: AppGroupStore.open, keychain: KeychainStore.open)
    }

    static func open(
        group: () -> Result<SharedStore, StorageFault>,
        keychain: () -> Result<SharedStore, StorageFault>
    ) -> Result<SharedFiles, StorageFault> {
        switch group() {
        case .success(let store):
            return .success(SharedFiles(store: store, groupFault: nil))
        case .failure(let groupFault):
            return keychain()
                .map { SharedFiles(store: $0, groupFault: groupFault) }
                .mapError { StorageFault(code: "\(groupFault.code) \($0.code)") }
        }
    }

    private static let status = "status.json"
    private static let reply = "reply.json"
    private static let voiceLevels = "levels.json"
    private static let liveWords = "live-words"
    private static let keyboardSeen = "keyboard-seen"
    private static let requestPrefix = "request-"

    public func readStatus() -> SharedStatus? { read(SharedStatus.self, Self.status) }

    public func writeStatus(_ status: SharedStatus) {
        write(status, Self.status)
        DarwinNote.post(Bridge.Note.status)
    }

    /// The session an earlier run of the app left open, only once: were it still there while the app
    /// starts the microphone, a crash in that start would repeat at every launch.
    public func takeSession() -> SharedStatus.Session? {
        guard var status = readStatus(), let session = status.session else { return nil }
        status.session = nil
        writeStatus(status)
        return session
    }

    public func readReply() -> KeyboardReply? { read(KeyboardReply.self, Self.reply) }

    public func writeReply(_ reply: KeyboardReply) {
        write(reply, Self.reply)
        DarwinNote.post(Bridge.Note.reply)
    }

    public func enqueue(_ request: KeyboardRequest) {
        let name = String(format: "%@%013.0f-%@.json", Self.requestPrefix, request.at, request.id)
        write(request, name)
        DarwinNote.post(Bridge.Note.request)
    }

    /// Every queued request, oldest first; each is removed as it is read.
    public func takeRequests() -> [KeyboardRequest] {
        store.names(prefix: Self.requestPrefix).compactMap { name in
            defer { store.remove(name) }
            return read(KeyboardRequest.self, name)
        }
    }

    /// The keyboard has been open with Full Access on. iOS tells only the keyboard about that switch.
    public var keyboardWasSeen: Bool { store.read(Self.keyboardSeen) != nil }

    public func markKeyboardSeen() {
        guard !keyboardWasSeen else { return }
        store.write(Self.keyboardSeen, Data([1]))
    }

    /// The voice levels of the recording under way, written up to 20 times a second.
    public var levels: VoiceLevels {
        get { read(VoiceLevels.self, Self.voiceLevels) ?? VoiceLevels() }
        set { write(newValue, Self.voiceLevels) }
    }

    /// The end of what was said so far in the recording under way; empty when its voice only hears
    /// finished recordings. Display only (LT-3).
    public var liveWords: String {
        get { store.read(Self.liveWords).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        set { store.write(Self.liveWords, Data(newValue.utf8)) }
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = store.read(name) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        store.write(name, data)
    }
}

/// Darwin notifications: the one signal that crosses from the keyboard's process to the app's.
/// They carry no payload; the receiver reads the App Group files.
public enum DarwinNote {
    private static var handlers: [String: () -> Void] = [:]
    // Darwin centers want a non-null observer token; this object only identifies us.
    private static let token = NSObject()

    public static func post(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center, CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Runs `handler` on the main queue each time `name` is posted. One handler per name.
    public static func observe(_ name: String, handler: @escaping () -> Void) {
        let isNew = handlers[name] == nil
        handlers[name] = handler
        guard isNew else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center, Unmanaged.passUnretained(token).toOpaque(),
            { _, _, cfName, _, _ in
                guard let name = cfName?.rawValue as String? else { return }
                DispatchQueue.main.async { DarwinNote.handlers[name]?() }
            },
            name as CFString, nil, .deliverImmediately
        )
    }
}
