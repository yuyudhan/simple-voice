// FilePath: apps/mobile/ios-ui-tests/KeyboardTests/LongDictationTests.swift
// A dictation outlives its keyboard: closing it, another app or the lock screen never throws words away.

import XCTest

@MainActor
private final class Field: DictationHost {
    let hasFullAccess = true
    var isFieldConnected = true
    private(set) var faces: [PillFace] = []
    private(set) var typed: [String] = []

    func showStatus(_ face: PillFace) { faces.append(face) }
    func showMic(_ state: MicState) {}
    func useFullKeyboard(_ allowed: Bool?) {}
    func useHaptics(_ allowed: Bool) {}
    func playHaptic(_ moment: HapticMoment) {}
    func showLevels(_ levels: VoiceLevels) {}
    func insertDictation(_ text: String) { typed.append(text) }
    func openApp(_ url: URL, completion: @escaping (Bool) -> Void) { completion(true) }
}

@MainActor
final class LongDictationTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private lazy var open = { [folder] in
        SharedFiles.open(
            group: { AppGroupStore.open(container: folder) },
            keychain: { .failure(StorageFault(code: "K1")) })
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func status(recordingSince start: Double? = nil, request: String? = nil) -> SharedStatus {
        let now = Date().timeIntervalSince1970 * 1000
        return SharedStatus(
            line: "Ready", ready: true, needsKey: false, maxSeconds: 1800,
            session: .init(endsAt: now + 600_000, aliveAt: now),
            recording: start.map { .init(startedAt: now - $0 * 1000, requestId: request) }, updatedAt: now)
    }

    private func keyboard(in field: Field) -> DictationController {
        let keyboard = DictationController(host: field, open: open)
        keyboard.prepare()
        keyboard.appear()
        return keyboard
    }

    func testARecordingGoesOnWithoutItsKeyboardAndTheNextOneFinishesIt() throws {
        let app = try open().get()
        app.writeStatus(status())
        let closed = Field()
        let first = keyboard(in: closed)
        first.micTapped()
        let start = try XCTUnwrap(app.takeRequests().last)
        app.writeStatus(status(recordingSince: 0, request: start.id))
        app.writeReply(KeyboardReply(requestId: start.id, kind: .recording))
        first.appear()
        first.disappear()
        closed.isFieldConnected = false
        XCTAssertEqual(app.takeRequests(), [], "closing the keyboard must not cancel the recording")

        app.writeStatus(status(recordingSince: 75, request: start.id))
        app.liveWords = "and then we"
        let field = Field()
        let second = keyboard(in: field)
        XCTAssertEqual(field.faces.last, .recording(seconds: 75, words: "and then we"))

        second.micTapped()
        let stop = try XCTUnwrap(app.takeRequests().last)
        XCTAssertEqual(stop.kind, .stop)
        app.writeStatus(status())
        app.writeReply(KeyboardReply(requestId: stop.id, kind: .text, text: "Every word. ", historyId: 3))
        second.appear()
        second.appear()
        XCTAssertEqual(field.typed, ["Every word. "])
        XCTAssertEqual(app.takeRequests().map(\.kind), [.ack])
    }

    /// A call or the lock screen's stop button ends the recording: no keyboard asked for that text.
    func testTheTextOfARecordingThatEndedByItselfIsTyped() throws {
        let app = try open().get()
        app.writeStatus(status(recordingSince: 20, request: "first"))
        let field = Field()
        let keyboard = keyboard(in: field)
        app.writeReply(KeyboardReply(requestId: "first", kind: .text, text: "Until the call. ", historyId: 4))
        keyboard.appear()
        XCTAssertEqual(field.typed, ["Until the call. "])
    }

    /// iOS closes the app: it sends no word of it, and its last status only grows old.
    func testAKeyboardLeftOpenSaysThatTheAppIsGone() throws {
        let app = try open().get()
        app.writeStatus(status(recordingSince: 20, request: "first"))
        let field = Field()
        let keyboard = keyboard(in: field)
        XCTAssertEqual(field.faces.last, .recording(seconds: 20, words: ""))

        var old = status(recordingSince: 40, request: "first")
        old.session?.aliveAt -= 20_000
        app.writeStatus(old)
        let closed = PillFace.error("Simple Voice closed · tap the mic")
        let told = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in MainActor.assumeIsolated { field.faces.contains(closed) } }, object: nil)
        wait(for: [told], timeout: 6)
        withExtendedLifetime(keyboard) {}
    }

    func testAKeyboardLeftOpenOffersRetryOnceTheAppIsBack() throws {
        let app = try open().get()
        app.writeStatus(status(recordingSince: 20, request: "first"))
        let field = Field()
        let keyboard = keyboard(in: field)
        var back = status()
        back.unsentId = 5
        app.writeStatus(back)
        keyboard.appear()
        XCTAssertEqual(field.faces.last, .retry("Not sent · tap to retry"))
    }

    func testARecordingTheAppStoppedWaitsForItsText() throws {
        let app = try open().get()
        app.writeStatus(status(recordingSince: 20, request: "first"))
        let field = Field()
        let keyboard = keyboard(in: field)
        var writing = status()
        writing.working = true
        app.writeStatus(writing)
        keyboard.appear()
        XCTAssertEqual(field.faces.last, .working("Transcribing"))
    }

    func testADictationThatFailedMeanwhileCanBeRetriedFromAnyKeyboard() throws {
        let app = try open().get()
        var left = status()
        left.unsentId = 9
        app.writeStatus(left)
        let field = Field()
        let keyboard = keyboard(in: field)
        XCTAssertEqual(field.faces.last, .retry("Not sent · tap to retry"))
        keyboard.statusTapped()
        let retry = try XCTUnwrap(app.takeRequests().last)
        XCTAssertEqual(retry.kind, .retry)
        XCTAssertEqual(retry.historyId, 9)
    }

    func testACopiedTextIsToldOnce() throws {
        let app = try open().get()
        var left = status()
        left.copiedAt = Date().timeIntervalSince1970 * 1000
        app.writeStatus(left)
        let field = Field()
        _ = keyboard(in: field)
        XCTAssertEqual(field.faces.last, .quiet("Last dictation copied · paste it"))
        let next = Field()
        _ = keyboard(in: next)
        XCTAssertEqual(next.faces.last, .ready("Ready"))
    }
}
