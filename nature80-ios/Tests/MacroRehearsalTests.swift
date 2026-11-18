import XCTest
@testable import Nature80Client

final class MacroRehearsalTests: XCTestCase {
    func testRequiresEachManualTransitionAndReplaysExactBytesOnlyOnce() throws {
        var run = MacroRehearsal()
        let original = "let x = 2\n\tprint(x)"
        run.pressMacro()
        run.switchToUSB()
        XCTAssertEqual(run.phase, .review)
        try run.store(original)
        try run.store("replacement")
        run.pressMacro()
        XCTAssertEqual(run.phase, .stored)
        run.switchToUSB()
        run.advance(upTo: 99)
        XCTAssertTrue(run.output.isEmpty)
        run.pressMacro()
        run.advance(upTo: 4)
        XCTAssertEqual(String(decoding: run.output, as: UTF8.self), "let ")
        XCTAssertFalse(run.matches)
        run.advance(upTo: .max)
        XCTAssertTrue(run.matches)
        run.pressMacro()
        run.advance(upTo: 99)
        XCTAssertEqual(run.phase, .complete)
        XCTAssertEqual(run.output, Data(original.utf8))
    }

    func testStopDiscardsSlotAndPreservesOnlyTypedPrefix() throws {
        var run = MacroRehearsal()
        try run.store("abc")
        run.switchToUSB()
        run.pressMacro()
        run.advance(upTo: 1)
        run.stop()
        run.pressMacro()
        run.advance(upTo: 99)
        XCTAssertEqual(run.phase, .stopped)
        XCTAssertTrue(run.staged.isEmpty)
        XCTAssertFalse(run.matches)
        XCTAssertEqual(run.output, Data("a".utf8))
    }

    func testInvalidInputNeverStages() {
        for text in ["", "\r\n", "한글", String(repeating: "x", count: 16385)] {
            var run = MacroRehearsal()
            XCTAssertThrowsError(try run.store(text))
            XCTAssertTrue(run.staged.isEmpty)
            XCTAssertEqual(run.phase, .review)
        }
    }
}
