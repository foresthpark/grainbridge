import Foundation
import XCTest
@testable import GrainBridge

final class LookHistoryTests: XCTestCase {
    private let a = Look(film: "kodak_portra_400"), b = Look(film: "kodak_ektar_100"), c = Look(film: "kodak_gold_200")

    func testRecordSkipsDuplicates() {
        var history = LookHistory(start: a)
        history.record(a)
        XCTAssertEqual(history.entries, [a])
        XCTAssertFalse(history.canUndo)
    }

    func testUndoRedoWalk() {
        var history = LookHistory(start: a)
        history.record(b)
        history.record(c)
        XCTAssertEqual(history.undo(), b)
        history.record(b)
        XCTAssertEqual(history.entries, [a, b, c], "the look undo just restored is not a new step")
        XCTAssertEqual(history.undo(), a)
        XCTAssertNil(history.undo())
        XCTAssertEqual(history.redo(), b)
        history.record(c.withFormat(56))
        XCTAssertFalse(history.canRedo, "a new change after undo drops the redo steps")
        XCTAssertEqual(history.entries, [a, b, c.withFormat(56)])
    }

    func testLimit() {
        var history = LookHistory(start: a)
        for i in 0..<105 { history.record(a.withFormat(Double(10 + i))) }
        XCTAssertEqual(history.entries.count, LookHistory.limit)
        XCTAssertEqual(history.entries.last, a.withFormat(114))
        XCTAssertTrue(history.canUndo)
    }

    func testPreviousIsTheLookBefore() {
        var history = LookHistory(start: a)
        XCTAssertNil(history.previous)
        history.record(b)
        XCTAssertEqual(history.previous, a)
    }
}

private extension Look {
    func withFormat(_ millimetres: Double) -> Look {
        var look = self
        look.formatLongEdgeMM = millimetres
        return look
    }
}
