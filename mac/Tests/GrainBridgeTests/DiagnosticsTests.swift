import Foundation
import XCTest
@testable import GrainBridge

/// Help > Copy diagnostics promises no file names or paths, including in the last error.
@MainActor
final class DiagnosticsTests: XCTestCase {
    func testErrorsLoseTheirPathsAndNames() {
        let known = ["DSCF8527 3.RAF", "DSCF8527 3"]
        let cases: [(String, String)] = [
            ("Cannot save the result to /Volumes/Volume2/Photo Library/Oct 23 2026: permission denied.",
             "Cannot save the result to <path>: permission denied."),
            ("Select DSCF8527 3.RAF again.", "Select <name> again."),
            ("Wrote IMG_1234.CR3 uncropped.", "Wrote <name> uncropped."),
            ("The image engine is missing at ~/Applications/x. Rebuild the app.", "The image engine is missing at <path>. Rebuild the app."),
            ("Capture One is not running. Open it, then try again.", "Capture One is not running. Open it, then try again."),
        ]
        for (message, expected) in cases {
            XCTAssertEqual(BridgeModel.scrubbed(message, known: known), expected)
        }
    }

    func testMacModelIsReported() {
        XCTAssertFalse(BridgeModel.macModel.isEmpty)
    }
}
