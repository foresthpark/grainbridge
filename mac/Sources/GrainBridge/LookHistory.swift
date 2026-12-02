// Undo, redo and A/B swap of looks (IMPLEMENTATION Step 28): settled look changes for the open photo.
import Foundation

/// Settled looks in order, with the position of the one on screen. Restoring a look moves the position, so the
/// look change that follows records nothing new.
struct LookHistory {
    static let limit = 100
    private(set) var entries: [Look]
    private(set) var index = 0

    init(start: Look) { entries = [start] }

    var canUndo: Bool { index > 0 }
    var canRedo: Bool { index < entries.count - 1 }
    /// The look before the one on screen, for A/B swap.
    var previous: Look? { canUndo ? entries[index - 1] : nil }

    mutating func record(_ look: Look) {
        guard look != entries[index] else { return }
        entries.removeSubrange((index + 1)...)
        entries.append(look)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        index = entries.count - 1
    }

    mutating func undo() -> Look? {
        guard canUndo else { return nil }
        index -= 1
        return entries[index]
    }

    mutating func redo() -> Look? {
        guard canRedo else { return nil }
        index += 1
        return entries[index]
    }
}

extension BridgeModel {
    func undoLook() { if let restored = history.undo() { look = restored } }
    func redoLook() { if let restored = history.redo() { look = restored } }

    /// The look before this one. It becomes a new step, so swapping again comes back.
    func swapWithPreviousLook() { if let previous = history.previous { look = previous } }
}
