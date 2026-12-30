// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/Bridge.swift
// What the iPhone keyboard and the app share (App Group, else keychain): a status the app
// keeps current, a queue of keyboard requests, the app's latest reply and the microphone level.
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
        public static let endSession = "dev.yuyudhan.simplevoice.endSession"
    }

    /// A session whose heartbeat is older than this is gone (the app was closed or killed).
    public static let aliveWindow: TimeInterval = 15
}

/// How much room the keyboard takes (MB-12), as Rust's `KeyboardStyle` serializes it: one short
/// bar that leaves the screen to the app being typed in (the default, MB-14), or the full keyboard.
public enum KeyboardStyle: String, Codable, Equatable {
    case full, compact
}

/// One thing in the keyboard's top bar after the status line.
public enum BarItem: Equatable {
    /// Tap to dictate, tap again to stop and insert the text.
    case mic
    /// Stops the recording and throws it away: nothing is sent or typed.
    case cancel
    /// The globe key, shown only where iOS asks for one.
    case nextKeyboard
}

/// How much room the keyboard takes right now: the full keyboard or the compact bar (the
/// Android keyboard's `KeyboardSize`).
public enum KeyboardSize: Equatable {
    case full, compact

    /// `style` is the user's setting (`nil` before the app wrote one): compact unless they chose
    /// the full keyboard.
    public static func of(style: KeyboardStyle?) -> KeyboardSize {
        style == .full ? .full : .compact
    }

    /// The full keyboard types with its key rows; the compact bar has none.
    public var showsKeyRows: Bool { self == .full }

    /// The top bar after the status line, start to end.
    public var barItems: [BarItem] {
        switch self {
        case .full: return [.mic]
        case .compact: return [.mic, .cancel, .nextKeyboard]
        }
    }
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
    /// `nil` in a status written before the setting existed, which shows the compact bar.
    public var keyboardStyle: KeyboardStyle?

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

        public init(startedAt: Double) {
            self.startedAt = startedAt
        }
    }

    public init(
        line: String, ready: Bool, needsKey: Bool, maxSeconds: Int, session: Session?,
        recording: Recording?, updatedAt: Double, keyboardStyle: KeyboardStyle? = nil
    ) {
        self.line = line
        self.ready = ready
        self.needsKey = needsKey
        self.maxSeconds = maxSeconds
        self.session = session
        self.recording = recording
        self.updatedAt = updatedAt
        self.keyboardStyle = keyboardStyle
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

public enum ReplyKind: String, Codable {
    case recording, text, noSpeech, failed, error, sessionEnded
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
    private static let level = "level"
    private static let keyboardSeen = "keyboard-seen"
    private static let requestPrefix = "request-"

    public func readStatus() -> SharedStatus? { read(SharedStatus.self, Self.status) }

    public func writeStatus(_ status: SharedStatus) {
        write(status, Self.status)
        DarwinNote.post(Bridge.Note.status)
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

    /// The microphone level, 0 to 1, written about 12 times a second while recording.
    public var level: Float {
        get {
            guard let data = store.read(Self.level), let text = String(data: data, encoding: .utf8) else { return 0 }
            return Float(text) ?? 0
        }
        set { store.write(Self.level, Data(String(newValue).utf8)) }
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
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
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
