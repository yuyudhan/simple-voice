// FilePath: apps/mobile/plugins/sv-native/ios/Tests/SvSharedTests/KeyboardAccessTests.swift
// The keyboard must tell Full Access being off from the shared storage being out of reach.

import Foundation
import XCTest

@testable import SvShared

final class KeyboardAccessTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: folder)
    }

    private func refuseWrites() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    }

    private func files(keychain: Result<SharedStore, StorageFault>) -> Result<SharedFiles, StorageFault> {
        SharedFiles.open(group: { AppGroupStore.open(container: folder) }, keychain: { keychain })
    }

    private let noKeychain = Result<SharedStore, StorageFault>.failure(StorageFault(code: "K-34018"))

    func testAnUnreachableStorageIsNotCalledMissingFullAccess() throws {
        try refuseWrites()
        let access = KeyboardAccess.of(reportedOn: true, storage: files(keychain: noKeychain))
        XCTAssertEqual(access, .unreachable(StorageFault(code: "G2 K-34018")))
        XCTAssertEqual(access.message, "Can't reach the app's storage · code G2 K-34018")
    }

    func testFullAccessOffSaysSo() throws {
        try refuseWrites()
        let access = KeyboardAccess.of(reportedOn: false, storage: files(keychain: noKeychain))
        XCTAssertEqual(access.message, "Allow Full Access for Simple Voice")
    }

    func testAWriteToTheGroupOutweighsAStaleReport() {
        let storage = files(keychain: noKeychain)
        XCTAssertEqual(KeyboardAccess.of(reportedOn: false, storage: storage, groupProvesAccess: true), .open)
        XCTAssertEqual(KeyboardAccess.of(reportedOn: false, storage: storage, groupProvesAccess: false), .off)
    }

    func testTheKeychainFallbackDoesNotProveFullAccess() throws {
        let other = folder.appendingPathComponent("keychain")
        let keychain = AppGroupStore.open(container: other)
        try refuseWrites()
        let storage = files(keychain: keychain)
        XCTAssertEqual(try storage.get().groupFault, StorageFault(code: "G2"))
        XCTAssertEqual(KeyboardAccess.of(reportedOn: false, storage: storage, groupProvesAccess: true), .off)
        XCTAssertEqual(KeyboardAccess.of(reportedOn: true, storage: storage), .open)
    }

    func testAccessSwitchedOnLaterIsSeen() throws {
        try refuseWrites()
        XCTAssertThrowsError(try files(keychain: noKeychain).get())
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        XCTAssertNoThrow(try files(keychain: noKeychain).get())
    }
}
