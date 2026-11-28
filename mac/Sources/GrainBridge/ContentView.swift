// Port of app/src/App.tsx: the window layout, the toolbar with Open and Apply, and the compare key. The originals are in commit ebfb0c9.
import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var model: BridgeModel
    @State private var isComparing = false
    @State private var isDragging = false
    @State private var compareKeyMonitor: Any?
    @State private var isShowingBatch = false

    private static let compareKey = "\\"

    var body: some View {
        VStack(spacing: 0) {
            if let message = model.errorMessage {
                Text(message)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.red)
            }
            HStack(spacing: 0) {
                StockList(model: model).frame(width: 220)
                Divider()
                PreviewCanvas(model: model, isComparing: $isComparing)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                Adjustments(model: model, isDragging: $isDragging).frame(width: 300)
            }
            Divider()
            statusBar
        }
        .toolbar { toolbar }
        .onChange(of: model.look) { Task { await model.lookChanged(isDragging: isDragging) } }
        .onAppear(perform: installCompareKey)
        .sheet(isPresented: $isShowingBatch) { BatchSheet(model: model) }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(model.isOpening ? "Opening" : "Open selected image") { Task { await model.openSelected() } }
                .keyboardShortcut("o")
                .disabled(model.isOpening || model.isApplying || model.isPlacing)
        }
        ToolbarItem(placement: .principal) {
            Text(model.image.map { "\($0.name)  \($0.width)×\($0.height)" } ?? "No image open")
                .foregroundStyle(.secondary)
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Batch apply") { isShowingBatch = true }
                .help("Apply one look to every image selected in Capture One")
                .disabled(model.isApplying || model.isPlacing || model.isBatchRunning)
        }
        ToolbarItem(placement: .primaryAction) {
            Button(model.isApplying ? "Applying" : "Apply") { Task { await model.apply() } }
                .keyboardShortcut(.defaultAction)
                .disabled(model.preview == nil || model.isApplying || model.isPlacing)
        }
    }

    private var statusBar: some View {
        HStack {
            Text(model.status ?? "")
            Spacer()
            if let backend = model.backend { Text(backend) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    /// Hold the compare key to see the original. Ignored while typing, e.g. in the stock search.
    private func installCompareKey() {
        guard compareKeyMonitor == nil else { return }
        compareKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            guard event.charactersIgnoringModifiers == Self.compareKey,
                  !(NSApp.keyWindow?.firstResponder is NSText) else { return event }
            isComparing = event.type == .keyDown
            return nil
        }
    }
}
