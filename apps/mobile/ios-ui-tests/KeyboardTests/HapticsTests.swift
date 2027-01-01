// FilePath: apps/mobile/ios-ui-tests/KeyboardTests/HapticsTests.swift
// When the keyboard asks for a tap (MB-20). A simulator cannot vibrate, so these listen to what would play.

import XCTest

@MainActor
private final class Felt: HapticOutput {
    private(set) var moments: [HapticMoment] = []

    func play(_ moment: HapticMoment) { moments.append(moment) }
}

/// The keyboard around the keys and the dictation, wired as KeyboardViewController does it.
@MainActor
private final class Hand: KeyButtonDelegate, TopBarDelegate, DictationHost {
    let felt = Felt()
    private(set) lazy var haptics = Haptics { [felt] in felt }
    private(set) var typed = 0
    var hasFullAccess = true
    var isFieldConnected = true

    func keyTouched() { haptics.play(.key) }
    func keyTapped(_ key: Key) { typed += 1 }
    func keyLongPressed(_ key: Key) {}
    func spaceDragged(by offset: Int) {}
    func micTapped() {}
    func statusTapped() {}
    func suggestionTapped(_ word: String) {}
    func showStatus(_ face: PillFace) {}
    func showMic(_ state: MicState) {}
    func useFullKeyboard(_ allowed: Bool?) {}
    func useHaptics(_ allowed: Bool) { haptics.isOn = allowed }
    func playHaptic(_ moment: HapticMoment) { haptics.play(moment) }
    func showLevels(_ levels: VoiceLevels) {}
    func insertDictation(_ text: String) {}
    func openApp(_ url: URL, completion: @escaping (Bool) -> Void) { completion(false) }
}

@MainActor
final class HapticsTests: XCTestCase {
    private let hand = Hand()
    private let palette = Palette.of(UITraitCollection(userInterfaceStyle: .light))
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func open() -> Result<SharedFiles, StorageFault> {
        SharedFiles.open(
            group: { [folder] in AppGroupStore.open(container: folder) },
            keychain: { .failure(StorageFault(code: "K1")) })
    }

    // MARK: Keys

    private func press(_ key: Key, for seconds: TimeInterval = 0) {
        let button = KeyButton(key: key, palette: palette)
        button.delegate = hand
        button.touchesBegan([], with: nil)
        if seconds > 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        button.touchesEnded([], with: nil)
    }

    func testEveryKeyOfEveryViewIsFeltOnce() {
        hand.haptics.isOn = true
        let rows = [Layer.letters, .numbers, .symbols].flatMap { KeyLayout.rows($0).joined() }
        let bars = [KeyboardSize.compact, .full(.english), .full(.developer), .full(.keys)].flatMap(KeyLayout.barKeys)
        let page = KeyLayout.page + KeyLayout.pageSymbols + KeyLayout.pageShortcuts
        for key in rows + bars + KeyLayout.developer + page + [.openKeyboard, .foldKeyboard] {
            let before = hand.felt.moments.count
            press(key)
            XCTAssertEqual(Array(hand.felt.moments.dropFirst(before)), [.key], "\(key)")
        }
    }

    func testAHeldBackspaceIsFeltOnceHoweverMuchItDeletes() {
        hand.haptics.isOn = true
        press(.backspace, for: 0.8)
        XCTAssertGreaterThan(hand.typed, 3)
        XCTAssertEqual(hand.felt.moments, [.key])
    }

    func testTheMicIsFeltAsItIsTouched() throws {
        hand.haptics.isOn = true
        let bar = TopBar(palette: palette, delegate: hand)
        let mic = try XCTUnwrap(bar.subviews.compactMap { $0 as? UIButton }.first)
        // A test bundle has no application to send a control's actions, so this sends them.
        for action in mic.actions(forTarget: bar, forControlEvent: .touchDown) ?? [] {
            bar.perform(Selector(action))
        }
        XCTAssertEqual(hand.felt.moments, [.key])
    }

    func testTheSwitchOffKeepsEverythingStill() {
        hand.haptics.isOn = true
        hand.haptics.isOn = false
        press(.space)
        hand.playHaptic(.failure)
        XCTAssertEqual(hand.felt.moments, [])
        XCTAssertEqual(hand.typed, 1)
    }

    // MARK: Whether it may

    func testWithoutFullAccessNothingIsAsked() {
        XCTAssertFalse(Haptics.isAllowed(access: .off, switchedOn: true))
        XCTAssertFalse(Haptics.isAllowed(access: .open, switchedOn: false))
        XCTAssertTrue(Haptics.isAllowed(access: .open, switchedOn: true))
        XCTAssertTrue(Haptics.isAllowed(access: .open, switchedOn: nil), "on by default")
        XCTAssertTrue(Haptics.isAllowed(access: .unreachable(StorageFault(code: "G2")), switchedOn: nil))
    }

    func testTheKeyboardFollowsTheAppsSwitchAndFullAccess() throws {
        let app = try open().get()
        for (switchedOn, access, isOn) in [
            (true, true, true), (false, true, false), (nil, true, true), (true, false, false),
        ] as [(Bool?, Bool, Bool)] {
            app.writeStatus(status(haptics: switchedOn))
            hand.hasFullAccess = access
            let keyboard = DictationController(host: hand, open: open)
            keyboard.prepare()
            keyboard.appear()
            XCTAssertEqual(hand.haptics.isOn, isOn, "switch \(String(describing: switchedOn)), access \(access)")
        }
    }

    // MARK: Dictation

    private func status(
        haptics: Bool? = nil, recordingSince start: Double? = nil, request: String? = nil
    ) -> SharedStatus {
        let now = Date().timeIntervalSince1970 * 1000
        var status = SharedStatus(
            line: "Ready", ready: true, needsKey: false, maxSeconds: 300,
            session: .init(endsAt: now + 600_000, aliveAt: now),
            recording: start.map { .init(startedAt: now - $0 * 1000, requestId: request) }, updatedAt: now)
        status.keyboardHaptics = haptics
        return status
    }

    /// A keyboard whose recording the app has started, and that recording's request.
    private func recording(_ app: SharedFiles) throws -> DictationController {
        app.writeStatus(status())
        let keyboard = DictationController(host: hand, open: open)
        keyboard.prepare()
        keyboard.appear()
        keyboard.micTapped()
        XCTAssertEqual(hand.felt.moments, [], "nothing records yet")
        let start = try XCTUnwrap(app.takeRequests().last)
        app.writeStatus(status(recordingSince: 0, request: start.id))
        app.writeReply(KeyboardReply(requestId: start.id, kind: .recording))
        keyboard.appear()
        XCTAssertEqual(hand.felt.moments, [.recordingStarted])
        return keyboard
    }

    func testARecordingIsFeltWhenItStartsAndStopsAndItsFailureToo() throws {
        let app = try open().get()
        let keyboard = try recording(app)
        keyboard.micTapped()
        XCTAssertEqual(hand.felt.moments, [.recordingStarted, .recordingStopped])
        let stop = try XCTUnwrap(app.takeRequests().last)
        app.writeReply(KeyboardReply(requestId: stop.id, kind: .failed, historyId: 7))
        keyboard.appear()
        keyboard.appear()
        XCTAssertEqual(hand.felt.moments, [.recordingStarted, .recordingStopped, .failure])
    }

    func testACancelledRecordingIsFeltToStop() throws {
        let app = try open().get()
        let keyboard = try recording(app)
        keyboard.cancelTapped()
        XCTAssertEqual(hand.felt.moments, [.recordingStarted, .recordingStopped])
    }

    func testARecordingThatGoesOnWithoutTheKeyboardIsNotFelt() throws {
        let app = try open().get()
        app.writeStatus(status(recordingSince: 20, request: "first"))
        let keyboard = DictationController(host: hand, open: open)
        keyboard.prepare()
        keyboard.appear()
        hand.isFieldConnected = false
        keyboard.disappear()
        XCTAssertEqual(hand.felt.moments, [])
    }

    func testAnErrorIsFelt() throws {
        let app = try open().get()
        app.writeStatus(status())
        let keyboard = DictationController(host: hand, open: open)
        keyboard.prepare()
        keyboard.appear()
        keyboard.micTapped()
        let start = try XCTUnwrap(app.takeRequests().last)
        app.writeReply(KeyboardReply(requestId: start.id, kind: .error, message: "The microphone is in use"))
        keyboard.appear()
        XCTAssertEqual(hand.felt.moments, [.failure])
    }
}
