// FilePath: apps/mobile/ios-ui-tests/KeyboardTests/FieldChangeTests.swift
// The keyboard leaves the text field alone while iOS swaps its state between `textWillChange` and
// `textDidChange`: a read in between can reach the state just freed, which ends the keyboard.

import ObjectiveC
import XCTest

/// Counts how often the field is read, in place of UIInputViewController's own getters.
@MainActor
private final class FieldReads {
    private(set) var count = 0
    private var originals: [(Method, IMP)] = []

    func start() throws {
        let proxy = #selector(getter: UIInputViewController.textDocumentProxy)
        let method = try XCTUnwrap(class_getInstanceMethod(UIInputViewController.self, proxy))
        typealias Getter = @convention(c) (UIInputViewController, Selector) -> UITextDocumentProxy
        let read = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let counted: @convention(block) (UIInputViewController) -> UITextDocumentProxy = { [weak self] in
            self?.count += 1
            return read($0, proxy)
        }
        originals.append((method, method_setImplementation(method, imp_implementationWithBlock(counted))))
    }

    func stop() {
        for (method, original) in originals { method_setImplementation(method, original) }
        originals = []
    }

    func during(_ work: () -> Void) -> Int {
        let before = count
        work()
        return count - before
    }
}

@MainActor
final class FieldChangeTests: XCTestCase {
    private let reads = FieldReads()
    private let keyboard = KeyboardViewController()

    override func setUp() async throws {
        keyboard.loadViewIfNeeded()
        try reads.start()
    }

    override func tearDown() async throws { reads.stop() }

    func testAKeyboardThatAppearsWhileItsFieldChangesReadsItAfterwards() {
        keyboard.viewWillAppear(false)
        XCTAssertEqual(
            reads.during {
                keyboard.textWillChange(nil)
                keyboard.viewDidAppear(false)
                keyboard.selectionDidChange(nil)
            }, 0)
        XCTAssertGreaterThan(reads.during { keyboard.textDidChange(nil) }, 0)
    }

    func testAKeyboardWhoseFieldIsSettledReadsItAsItAppears() {
        keyboard.viewWillAppear(false)
        keyboard.textWillChange(nil)
        keyboard.textDidChange(nil)
        XCTAssertGreaterThan(reads.during { keyboard.viewDidAppear(false) }, 0)
    }
}
