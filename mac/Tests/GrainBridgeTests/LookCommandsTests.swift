import AppKit
import XCTest
@testable import GrainBridge

/// Review fix 2: ⌘Z goes to the text only when the text has something to undo; otherwise it undoes the look.
@MainActor
final class LookCommandsTests: XCTestCase {
    func testUndoGoesToTextOnlyWithTextToUndo() {
        XCTAssertFalse(LookCommands.textHandles(undo: true, responder: nil))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [], backing: .buffered, defer: true)
        let field = NSTextView(frame: window.contentView!.bounds)
        field.allowsUndo = true
        window.contentView!.addSubview(field)
        XCTAssertFalse(LookCommands.textHandles(undo: true, responder: field), "focused but nothing typed")
        field.insertText("Por", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(LookCommands.textHandles(undo: true, responder: field))
        XCTAssertFalse(LookCommands.textHandles(undo: false, responder: field), "nothing to redo yet")
    }
}

final class WindowTitleTests: XCTestCase {
    func testTitleShowsTheVersion() {
        XCTAssertEqual(ContentView.windowTitle(version: "0.3.0"), "Grain Bridge 0.3.0")
        XCTAssertEqual(ContentView.windowTitle(version: nil), "Grain Bridge", "a build without a version shows the name alone")
    }
}

final class SidebarWidthTests: XCTestCase {
    /// The stock list is 200 to 480 px wide and never squeezes the photo below 400 px next to the 300 px column.
    func testWidthIsClamped() {
        XCTAssertEqual(SidebarDivider.clamped(320, windowWidth: 1600), 320)
        XCTAssertEqual(SidebarDivider.clamped(100, windowWidth: 1600), 200)
        XCTAssertEqual(SidebarDivider.clamped(900, windowWidth: 1600), 480)
        XCTAssertEqual(SidebarDivider.clamped(450, windowWidth: 1000), 300, "1000 - 300 column - 400 photo")
        XCTAssertEqual(SidebarDivider.clamped(450, windowWidth: 800), 200, "never below the minimum")
    }
}

final class InspectorSliderTests: XCTestCase {
    /// Sliders draw no tick marks, so values snap to the step themselves.
    func testValuesSnapToTheStepInsideTheRange() {
        XCTAssertEqual(InspectorSlider.snapped(0.537, step: 0.05, in: 0...2), 0.55, accuracy: 1e-9)
        XCTAssertEqual(InspectorSlider.snapped(-0.04, step: 0.1, in: -2...2), 0.0, accuracy: 1e-9)
        XCTAssertEqual(InspectorSlider.snapped(2.3, step: 0.05, in: 0...2), 2.0, accuracy: 1e-9)
        XCTAssertEqual(InspectorSlider.snapped(-13.4, step: 1, in: -20...20), -13, accuracy: 1e-9)
    }
}

final class CompareGridLayoutTests: XCTestCase {
    func testCountSaysHowManyLooks() {
        XCTAssertEqual(CompareGrid.countText(pinned: 4), "Comparing 5 looks: current and 4 pinned")
        XCTAssertEqual(CompareGrid.countText(pinned: 1), "Comparing 2 looks: current and 1 pinned")
    }

    /// The chosen columns (default 3), never more than there are cells.
    func testColumnsFollowTheChoice() {
        XCTAssertEqual(CompareGrid.defaultColumns, 3)
        XCTAssertEqual(CompareGrid.columnCount(chosen: 3, cells: 5), 3)
        XCTAssertEqual(CompareGrid.columnCount(chosen: 4, cells: 2), 2)
        XCTAssertEqual(CompareGrid.columnCount(chosen: 9, cells: 5), 4, "the picker offers 2 to 4")
        XCTAssertEqual(CompareGrid.columnCount(chosen: 2, cells: 1), 1)
    }
}

final class CompareGridConfirmTests: XCTestCase {
    func testConfirmNamesThePaperWhenComparingPapers() {
        let papers = ["kodak_portra_endura", "kodak_ektacolor_edge"].map { Look(film: "kodak_portra_400", paper: $0) }
        XCTAssertEqual(CompareGrid.confirmTitle(among: papers), "Use this paper")
        let films = [Look(film: "kodak_portra_400"), Look(film: "kodak_ektar_100")]
        XCTAssertEqual(CompareGrid.confirmTitle(among: films), "Use this look")
    }
}
