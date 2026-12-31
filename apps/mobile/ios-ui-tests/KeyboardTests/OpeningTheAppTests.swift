// FilePath: apps/mobile/ios-ui-tests/KeyboardTests/OpeningTheAppTests.swift
// A mic tap opens the app only when the app cannot record from where it is, and then by itself.

import XCTest

@MainActor
private final class FakeHost: DictationHost {
    let hasFullAccess = true
    let isFieldConnected = true
    private(set) var opened: [URL] = []
    private(set) var faces: [PillFace] = []

    func showStatus(_ face: PillFace) { faces.append(face) }
    func showMic(_ state: MicState) {}
    func useFullKeyboard(_ allowed: Bool?) {}
    func useHaptics(_ allowed: Bool) {}
    func playHaptic(_ moment: HapticMoment) {}
    func showLevels(_ levels: VoiceLevels) {}
    func insertDictation(_ text: String) {}
    func openApp(_ url: URL, completion: @escaping (Bool) -> Void) {
        opened.append(url)
        completion(true)
    }
}

@MainActor
final class OpeningTheAppTests: XCTestCase {
    private let host = FakeHost()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private lazy var keyboard = DictationController(host: host) { [folder] in
        SharedFiles.open(
            group: { AppGroupStore.open(container: folder) },
            keychain: { .failure(StorageFault(code: "K1")) })
    }

    /// The app's side of the shared folder.
    private func app() throws -> SharedFiles {
        try SharedFiles.open(
            group: { AppGroupStore.open(container: folder) },
            keychain: { .failure(StorageFault(code: "K1")) }
        ).get()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func tapMic(sessionEndsIn seconds: TimeInterval, aliveAgo: TimeInterval = 0) throws -> SharedFiles {
        let app = try app()
        let now = Date().timeIntervalSince1970 * 1000
        app.writeStatus(
            SharedStatus(
                line: "Ready", ready: true, needsKey: false, maxSeconds: 300,
                session: .init(endsAt: now + seconds * 1000, aliveAt: now - aliveAgo * 1000),
                recording: nil, updatedAt: now))
        keyboard.prepare()
        keyboard.micTapped()
        return app
    }

    private func answer(_ kind: ReplyKind, message: String? = nil, from app: SharedFiles) throws {
        let request = try XCTUnwrap(app.takeRequests().last)
        XCTAssertEqual(request.kind, .start)
        app.writeReply(KeyboardReply(requestId: request.id, kind: kind, message: message))
        keyboard.appear()
    }

    func testAReadyAppRecordsWithoutOpening() throws {
        let app = try tapMic(sessionEndsIn: 600)
        try answer(.recording, from: app)
        XCTAssertEqual(host.faces.last, .recording(seconds: 0))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2.5))
        XCTAssertEqual(host.opened, [])
    }

    /// iOS closed the app for its memory, or it was updated, moments ago: its last status looks alive.
    func testAnAppThatIsGoneIsOpenedByTheSameTap() throws {
        let app = try tapMic(sessionEndsIn: 600)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 4))
        XCTAssertEqual(host.opened, [Bridge.sessionURL])
        XCTAssertEqual(app.takeRequests().map(\.kind), [.start, .cancel, .startSession])
    }

    func testAnAppThatCannotTakeTheMicrophoneBackIsOpened() throws {
        let app = try tapMic(sessionEndsIn: 600)
        try answer(.openApp, from: app)
        XCTAssertEqual(host.opened, [Bridge.sessionURL])
    }

    func testDuringACallTheAppStaysClosed() throws {
        let app = try tapMic(sessionEndsIn: 600)
        try answer(.error, message: "A call or another app is using the microphone", from: app)
        XCTAssertEqual(host.opened, [])
        XCTAssertEqual(host.faces.last, .error("A call or another app is using the microphone"))
    }

    func testASessionWhoseTimeIsUpOpensTheApp() throws {
        _ = try tapMic(sessionEndsIn: -1)
        XCTAssertEqual(host.opened, [Bridge.sessionURL])
    }
}
