import CoreGraphics
import Foundation
import XCTest
@testable import GrainBridge

final class PreviewCacheTests: XCTestCase {
    private func frame(_ side: Int = 4) -> CGImage {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }

    private func key(_ format: Double, ev: Double = 0) -> PreviewCache.Key {
        var look = Look(film: "kodak_portra_400")
        look.formatLongEdgeMM = format
        return PreviewCache.Key(look: look, zoom: 1, lockedEV: ev)
    }

    func testEvictsLeastRecentlyUsed() {
        var cache = PreviewCache()
        for i in 0..<9 { cache.store(frame(), for: key(Double(10 + i))) }
        XCTAssertNil(cache.frame(for: key(10)))
        XCTAssertNotNil(cache.frame(for: key(18)))

        cache.clear()
        for i in 0..<8 { cache.store(frame(), for: key(Double(10 + i))) }
        XCTAssertNotNil(cache.frame(for: key(10)), "reading moves it to the front")
        cache.store(frame(), for: key(30))
        XCTAssertNotNil(cache.frame(for: key(10)))
        XCTAssertNil(cache.frame(for: key(11)))
    }

    /// A metering change re-measures the exposure; a frame from the old exposure must not come back.
    func testKeyIncludesLockedEV() {
        var cache = PreviewCache()
        cache.store(frame(), for: key(36, ev: 0.5))
        XCTAssertNil(cache.frame(for: key(36, ev: 1.0)))
    }

    func testByteLimitEvicts() {
        var cache = PreviewCache(byteLimit: 100)
        cache.store(frame(4), for: key(10)) // 64 bytes
        cache.store(frame(4), for: key(11))
        XCTAssertNil(cache.frame(for: key(10)))
        XCTAssertNotNil(cache.frame(for: key(11)))
        cache.store(frame(8), for: key(12)) // 256 bytes, over the limit alone: kept as the newest
        XCTAssertNotNil(cache.frame(for: key(12)))
    }
}
