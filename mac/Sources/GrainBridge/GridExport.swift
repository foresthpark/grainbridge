// Export the compare grid (IMPLEMENTATION Step 28): the current look and the pins as one JPEG, each with its name,
// for sharing a "which one?" question.
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

enum GridExport {
    static let cellWidth = 1200
    static let gap = 16
    static let titleBand = 40

    /// Cells in rows of `columns`, each frame scaled to `cellWidth` with its title on a dark band below.
    static func image(cells: [(frame: CGImage, title: String)], columns: Int = 2, cellWidth: Int = cellWidth) -> CGImage? {
        guard let first = cells.first?.frame else { return nil }
        let columns = min(columns, cells.count), rows = (cells.count + columns - 1) / columns
        let cellHeight = Int((Double(cellWidth) * Double(first.height) / Double(first.width)).rounded())
        let band = titleBand
        let width = columns * cellWidth + (columns + 1) * gap
        let height = rows * (cellHeight + band) + (rows + 1) * gap
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        let font = CTFontCreateUIFontForLanguage(.system, 24 * Double(cellWidth) / Double(Self.cellWidth), nil)
        for (index, cell) in cells.enumerated() {
            let column = index % columns, row = index / columns
            let x = gap + column * (cellWidth + gap)
            // Core Graphics counts y from the bottom.
            let top = height - gap - row * (cellHeight + band + gap)
            context.draw(cell.frame, in: CGRect(x: x, y: top - cellHeight, width: cellWidth, height: cellHeight))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: cell.title, attributes: [
                .font: font as Any, .foregroundColor: CGColor(gray: 1, alpha: 1),
            ]))
            context.textPosition = CGPoint(x: x + 8, y: top - cellHeight - band + 12)
            CTLineDraw(line, context)
        }
        return context.makeImage()
    }

    static func jpegData(_ image: CGImage, quality: Double = 0.9) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

extension BridgeModel {
    /// Something pinned, and every pin rendered, so no cell goes missing.
    var canExportGrid: Bool { !snapshots.isEmpty && snapshots.allSatisfy { $0.frame != nil } }

    /// The grid as shown (current look and pins, strength blended), or nil with nothing pinned.
    func gridExportImage() -> CGImage? {
        guard canExportGrid, let current = displayedPreview ?? preview else { return nil }
        let pinned = snapshots.compactMap { snapshot in
            snapshot.frame.map { (frame: blended($0, strength: snapshot.look.strength), title: snapshot.look.title(in: catalog)) }
        }
        let cells = [(frame: current, title: "Current: \(look.title(in: catalog))")] + pinned
        // The same columns as the grid on screen.
        let chosen = defaults.object(forKey: CompareGrid.columnsKey) as? Int ?? CompareGrid.defaultColumns
        return GridExport.image(cells: cells, columns: CompareGrid.columnCount(chosen: chosen, cells: cells.count))
    }

    /// Asks where to save the grid as a JPEG.
    func exportGrid() {
        guard let image = gridExportImage(), let data = GridExport.jpegData(image) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        panel.nameFieldStringValue = "\(self.image?.name ?? "Grain Bridge") compare.jpg"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url) } catch { errorMessage = "Could not save the grid: \(error.localizedDescription)" }
    }
}
