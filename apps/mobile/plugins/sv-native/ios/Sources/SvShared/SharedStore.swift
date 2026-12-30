// FilePath: apps/mobile/plugins/sv-native/ios/Sources/SvShared/SharedStore.swift
// Where the keyboard and the app keep what they share. The App Group folder is the natural
// place, but a free Apple ID (Personal Team) cannot provision App Groups; it can share a
// keychain access group, so that is the fallback. Both stores hold small JSON values by name.

import Foundation
import Security

/// Why the shared values cannot be reached, as a short code the keyboard shows:
/// `G1` the App Group is missing from this build, `G2` iOS refused a write to its folder;
/// `K1` the keychain group is missing from Info.plist, `K<status>` the keychain's own error.
public struct StorageFault: Error, Equatable {
    public let code: String
}

protocol SharedStore {
    func read(_ name: String) -> Data?
    func write(_ name: String, _ data: Data)
    func remove(_ name: String)
    /// Names starting with `prefix`, in name order.
    func names(prefix: String) -> [String]
}

/// Files in the App Group container (`SimpleVoice/`), written atomically.
struct AppGroupStore: SharedStore {
    let root: URL

    static func open() -> Result<SharedStore, StorageFault> {
        guard
            let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)
        else { return .failure(StorageFault(code: "G1")) }
        return open(container: container)
    }

    static func open(container: URL) -> Result<SharedStore, StorageFault> {
        let store = AppGroupStore(root: container.appendingPathComponent("SimpleVoice", isDirectory: true))
        // iOS can name the folder and still refuse to write in it, so only a write proves access.
        do {
            try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
            try Data([1]).write(to: store.root.appendingPathComponent("probe"), options: .atomic)
        } catch {
            return .failure(StorageFault(code: "G2"))
        }
        return .success(store)
    }

    func read(_ name: String) -> Data? { try? Data(contentsOf: root.appendingPathComponent(name)) }

    func write(_ name: String, _ data: Data) {
        try? data.write(to: root.appendingPathComponent(name), options: .atomic)
    }

    func remove(_ name: String) { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }

    func names(prefix: String) -> [String] {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return all.filter { $0.hasPrefix(prefix) }.sorted()
    }
}

/// Generic-password items in the shared keychain access group named by the `SVKeychainGroup`
/// Info.plist key (`$(AppIdentifierPrefix)dev.yuyudhan.simplevoice.shared`).
struct KeychainStore: SharedStore {
    private static let service = "dev.yuyudhan.simplevoice.bridge"
    private let group: String

    static func open() -> Result<SharedStore, StorageFault> {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SVKeychainGroup") as? String,
              !group.isEmpty, !group.hasPrefix("$(")
        else { return .failure(StorageFault(code: "K1")) }
        let store = KeychainStore(group: group)
        // A write is the only proof of access: reads of a missing item look the same either way.
        let status = store.save("probe", Data([1]))
        return status == errSecSuccess ? .success(store) : .failure(StorageFault(code: "K\(status)"))
    }

    private func base(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccessGroup as String: group,
            kSecAttrAccount as String: name,
        ]
    }

    func read(_ name: String) -> Data? {
        var query = base(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func write(_ name: String, _ data: Data) { _ = save(name, data) }

    private func save(_ name: String, _ data: Data) -> OSStatus {
        let update = [kSecValueData as String: data] as CFDictionary
        let status = SecItemUpdate(base(name) as CFDictionary, update)
        guard status == errSecItemNotFound else { return status }
        var add = base(name)
        add[kSecValueData as String] = data
        // The app reads requests while the phone is locked in a pocket.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil)
    }

    func remove(_ name: String) { SecItemDelete(base(name) as CFDictionary) }

    func names(prefix: String) -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccessGroup as String: group,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]]
        else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
            .filter { $0.hasPrefix(prefix) }
            .sorted()
    }
}
