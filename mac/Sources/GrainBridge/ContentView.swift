// Port of app/src/App.tsx: the window layout, the toolbar with Open and Apply, and the compare key. The originals are in commit ebfb0c9.
import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var model: BridgeModel
    @State private var isComparing = false
    @State private var isDragging = false
    @State private var compareKeyMonitor: Any?
    @AppStorage("sidebarWidth") private var sidebarWidth = SidebarDivider.defaultWidth
    @State private var draggedSidebarWidth: Double?

    private static let compareKey = "\\"

    /// The title bar: the app's name and version, so a bug report or screenshot shows which build it is.
    static func windowTitle(version: String?) -> String {
        ["Grain Bridge", version].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        VStack(spacing: 0) {
            if let update = model.availableUpdate { UpdateBanner(model: model, update: update) }
            if let message = model.errorMessage {
                Text(message)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.red)
            }
            // Drag the divider to widen the stock list for long stock names; the width is kept across launches.
            GeometryReader { window in
                HStack(spacing: 0) {
                    StockList(model: model)
                        .frame(width: SidebarDivider.clamped(draggedSidebarWidth ?? sidebarWidth, windowWidth: window.size.width))
                    SidebarDivider(savedWidth: $sidebarWidth, liveWidth: $draggedSidebarWidth, windowWidth: window.size.width)
                    PreviewCanvas(model: model, isComparing: $isComparing)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    Adjustments(model: model, isDragging: $isDragging).frame(width: SidebarDivider.columnWidth)
                }
            }
            Divider()
            statusBar
        }
        .navigationTitle(Self.windowTitle(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String))
        .toolbar { toolbar }
        .onChange(of: model.look) { Task { await model.lookChanged(isDragging: isDragging) } }
        .onAppear(perform: installCompareKey)
        .sheet(isPresented: $model.isShowingBatch) { BatchSheet(model: model) }
        .alert("Check for Grain Bridge updates at launch?", isPresented: $model.isAskingUpdateConsent) {
            Button("Check automatically") { Task { await model.setUpdateConsent(true) } }
            Button("Don't check", role: .cancel) { Task { await model.setUpdateConsent(false) } }
        } message: {
            Text("Grain Bridge asks GitHub for its latest version. Nothing else is sent. You can change this in Settings, and check any time from Help.")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // Both read Capture One's selection. Edit With and Edit In open images without them.
        ToolbarItem(placement: .navigation) {
            if Hosts.hasCaptureOne {
                Button(model.isOpening ? "Opening" : "Open selected image") { Task { await model.openSelected() } }
                    .keyboardShortcut("o")
                    .disabled(model.isOpening || model.isApplying || model.isPlacing)
            }
        }
        ToolbarItem(placement: .principal) {
            Text(model.image.map { "\($0.name)  \($0.width)×\($0.height)" } ?? "No image open")
                .foregroundStyle(.secondary)
        }
        ToolbarItem(placement: .primaryAction) {
            if Hosts.hasCaptureOne {
                Button("Batch apply") { model.isShowingBatch = true }
                    .help("Apply one look to every image selected in Capture One")
                    .disabled(model.isApplying || model.isPlacing || model.isBatchRunning)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button(model.isApplying ? "Applying" : "Apply") { Task { await model.apply() } }
                .keyboardShortcut(.defaultAction)
                .disabled(model.preview == nil || model.isApplying || model.isPlacing)
                .confirmationDialog("This file changed since Grain Bridge wrote it", isPresented: $model.isConfirmingReplace) {
                    Button("Replace") { Task { await model.apply(confirmed: true) } }
                } message: {
                    Text("Apply replaces the file, including any change made to it outside the editor's metadata.")
                }
        }
    }

    /// A newer release, from the update check (Updates.swift).
    private struct UpdateBanner: View {
        let model: BridgeModel
        let update: AvailableRelease

        var body: some View {
            HStack {
                Text("Grain Bridge \(update.version) is available.")
                Spacer()
                Button("Download") { NSWorkspace.shared.open(update.download) }
                Button("Release notes") { NSWorkspace.shared.open(update.page) }
                Button("Skip this version") { model.skipAvailableUpdate() }
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.15))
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
