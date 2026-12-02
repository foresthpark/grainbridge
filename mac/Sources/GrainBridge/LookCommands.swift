// Look menu and shortcuts (IMPLEMENTATION Step 28). Setting `model.look` re-renders through ContentView's onChange.
import AppKit
import SwiftUI

struct LookCommands: Commands {
    let model: BridgeModel

    var body: some Commands {
        // ⌘Z undoes look changes, except while typing, where it stays the text field's own undo.
        CommandGroup(replacing: .undoRedo) {
            Button("Undo look change") { textHandles(undo: true) ? send("undo:") : model.undoLook() }
                .keyboardShortcut("z")
            Button("Redo look change") { textHandles(undo: false) ? send("redo:") : model.redoLook() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        // Grain Bridge prints nothing; this frees ⌘P and ⇧⌘P.
        CommandGroup(replacing: .printItem) {}
        CommandMenu("Look") {
            Button("Swap with previous look") { model.swapWithPreviousLook() }
                .keyboardShortcut("b")
                .disabled(model.image == nil || model.history.previous == nil)
            Divider()
            Button("Previous paper") { stepPaper(by: -1) }
                .keyboardShortcut("[")
                .disabled(model.look.paper == nil)
            Button("Next paper") { stepPaper(by: 1) }
                .keyboardShortcut("]")
                .disabled(model.look.paper == nil)
            Divider()
            ForEach(Array(zip(["135", "645 / 6×6", "6×7"], Look.formats).enumerated()), id: \.offset) { index, format in
                Button("Format \(format.0)") { model.look.formatLongEdgeMM = format.1 }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Button(model.look.grainActive ? "Turn grain off" : "Turn grain on") { model.look.grainActive.toggle() }
                .keyboardShortcut("g")
            Divider()
            Button("Export compare grid…") { model.exportGrid() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!model.canExportGrid)
            Button("Compare papers") { Task { await model.compareAllPapers() } }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.image == nil || model.look.paper == nil)
            Button("Pin to compare grid") { Task { await model.addSnapshot() } }
                .keyboardShortcut("p")
                .disabled(!model.canAddSnapshot)
            Button(model.favourites.contains(model.look.film) ? "Remove film from favourites" : "Add film to favourites") {
                model.favourites.toggle(model.look.film)
            }
            .keyboardShortcut("d")
            .disabled(model.catalog == nil)
            Button(model.isShowingFilmInfo ? "Hide film info" : "Show film info") { model.isShowingFilmInfo.toggle() }
                .keyboardShortcut("i")
        }
    }

    private func textHandles(undo: Bool) -> Bool { Self.textHandles(undo: undo, responder: NSApp.keyWindow?.firstResponder) }

    /// A text field keeps ⌘Z only while it has typing to undo (or redo). SwiftUI often leaves the search field
    /// focused after clicks elsewhere, so focus alone would swallow the look's undo.
    static func textHandles(undo: Bool, responder: NSResponder?) -> Bool {
        guard let manager = (responder as? NSTextView)?.undoManager else { return false }
        return undo ? manager.canUndo : manager.canRedo
    }

    private func send(_ action: String) { NSApp.sendAction(Selector((action)), to: nil, from: nil) }

    private func stepPaper(by offset: Int) {
        guard let catalog = model.catalog else { return }
        model.look = model.look.steppingPaper(by: offset, in: catalog)
    }
}
