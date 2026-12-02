import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import GrainBridge

final class GridExportTests: XCTestCase {
    private func frame(_ width: Int, _ height: Int) -> CGImage {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }

    func testLayout() throws {
        let cells = (0..<3).map { (frame: frame(600, 400), title: "Look \($0)") }
        let image = try XCTUnwrap(GridExport.image(cells: cells, cellWidth: 600))
        XCTAssertEqual(image.width, 2 * 600 + 3 * GridExport.gap)
        XCTAssertEqual(image.height, 2 * (400 + GridExport.titleBand) + 3 * GridExport.gap)
    }

    func testFramesScaleToTheCellWidth() throws {
        let image = try XCTUnwrap(GridExport.image(cells: [(frame(2400, 1600), "Current")], cellWidth: 1200))
        XCTAssertEqual(image.width, 1200 + 2 * GridExport.gap, "one cell, one column")
        XCTAssertEqual(image.height, 800 + GridExport.titleBand + 2 * GridExport.gap)
    }

    func testJPEGRoundTrip() throws {
        let image = try XCTUnwrap(GridExport.image(cells: [(frame(300, 200), "A"), (frame(300, 200), "B")], cellWidth: 300))
        let data = try XCTUnwrap(GridExport.jpegData(image))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil)), 0, nil))
        XCTAssertEqual(decoded.width, image.width)
        XCTAssertEqual(decoded.height, image.height)
    }

    func testNoCellsNoImage() {
        XCTAssertNil(GridExport.image(cells: []))
    }
}
