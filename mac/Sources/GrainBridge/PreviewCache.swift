// Recent previews (IMPLEMENTATION Step 28): going back to a look just seen shows it without a render.
import CoreGraphics
import Foundation

/// The last settled previews of the open photo, least recently used first out. A 2400 px frame is about 15 MB and a
/// zoomed one up to about 48 MB, so it holds at most `capacity` frames and `byteLimit` bytes, always keeping the newest.
struct PreviewCache {
    static let capacity = 8
    static let defaultByteLimit = 256 << 20

    struct Key: Hashable {
        /// Strength aside: Grain Bridge blends it on top of the film preview.
        let look: Look
        let zoom: Double
        /// The image's measured exposure, which metering changes.
        let lockedEV: Double
    }

    private let byteLimit: Int
    private var entries: [(key: Key, frame: CGImage)] = []

    init(byteLimit: Int = PreviewCache.defaultByteLimit) { self.byteLimit = byteLimit }

    mutating func frame(for key: Key) -> CGImage? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        entries.append(entry)
        return entry.frame
    }

    mutating func store(_ frame: CGImage, for key: Key) {
        entries.removeAll { $0.key == key }
        entries.append((key, frame))
        func bytes() -> Int { entries.reduce(0) { $0 + $1.frame.bytesPerRow * $1.frame.height } }
        while entries.count > 1, entries.count > Self.capacity || bytes() > byteLimit { entries.removeFirst() }
    }

    mutating func clear() { entries.removeAll() }
}
