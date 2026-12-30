// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/KeyboardAccess.swift
// Whether the keyboard can reach the app, and what it says when it cannot. The two causes read
// alike from inside the keyboard but need different fixes, so each has its own message.

public enum KeyboardAccess: Equatable {
    case open
    /// Full Access is off in Settings.
    case off
    /// Full Access is on, but the shared storage is not reachable.
    case unreachable(StorageFault)

    /// Only Full Access lets a keyboard write to the App Group on an iPhone, so a write that worked
    /// outweighs iOS still reporting the switch as off. The simulator lets every keyboard write.
    #if targetEnvironment(simulator)
    public static let groupProvesAccess = false
    #else
    public static let groupProvesAccess = true
    #endif

    public static func of(
        reportedOn: Bool,
        storage: Result<SharedFiles, StorageFault>,
        groupProvesAccess: Bool = Self.groupProvesAccess
    ) -> KeyboardAccess {
        switch storage {
        case .success(let files):
            return reportedOn || (groupProvesAccess && files.groupFault == nil) ? .open : .off
        case .failure(let fault):
            return reportedOn ? .unreachable(fault) : .off
        }
    }

    /// The status line, or `nil` when nothing is in the way.
    public var message: String? {
        switch self {
        case .open: return nil
        case .off: return "Allow Full Access for Simple Voice"
        case .unreachable(let fault): return "Can't reach the app's storage · code \(fault.code)"
        }
    }
}
