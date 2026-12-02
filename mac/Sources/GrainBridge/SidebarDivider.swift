// The draggable edge of the stock list. Its width is kept across launches (ContentView's @AppStorage).
import AppKit
import SwiftUI

struct SidebarDivider: View {
    static let widthRange = 200.0...480.0
    static let defaultWidth = 240.0
    /// The right column's width and the least the photo keeps, so the list can't squeeze the photo away.
    static let columnWidth = 300.0
    static let minimumPhotoWidth = 400.0

    /// The saved width, written once when the drag ends.
    @Binding var savedWidth: Double
    /// The width while dragging, so a drag re-lays out the window but doesn't write settings every frame.
    @Binding var liveWidth: Double?
    let windowWidth: Double
    @State private var startWidth: Double?

    var body: some View {
        Divider()
            .overlay {
                // A wider hit area than the 1 px line.
                Color.clear.frame(width: 8).contentShape(Rectangle())
                    .onHover { inside in inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                    // Measured in window coordinates: the divider moves with the drag, so its own coordinates would
                    // shift under the pointer and the width would jitter.
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = startWidth ?? Self.clamped(savedWidth, windowWidth: windowWidth)
                            startWidth = start
                            liveWidth = Self.clamped(start + drag.translation.width, windowWidth: windowWidth)
                        }
                        .onEnded { _ in
                            if let liveWidth { savedWidth = liveWidth }
                            liveWidth = nil
                            startWidth = nil
                        })
            }
            .accessibilityLabel("Stock list width")
    }

    static func clamped(_ proposed: Double, windowWidth: Double) -> Double {
        let roomLeft = windowWidth - columnWidth - minimumPhotoWidth
        let upper = max(widthRange.lowerBound, min(widthRange.upperBound, roomLeft))
        return min(max(proposed, widthRange.lowerBound), upper)
    }
}
