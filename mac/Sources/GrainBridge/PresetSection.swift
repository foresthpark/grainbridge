// "Your presets" at the top of the stock list: apply, rename, duplicate, export, delete, import.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PresetSection: View {
    @Bindable var model: BridgeModel
    @State private var renaming: Preset?
    @State private var newName = ""

    var body: some View {
        Section {
            if model.presets.isEmpty {
                Text("Save a look from the right column to reuse it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.presets) { preset in
                let problem = model.presetProblem(preset)
                Button { model.applyPreset(preset) } label: { LookRow(model: model, look: preset.look, title: preset.name) }
                    .buttonStyle(.plain)
                    .foregroundStyle(problem == nil ? .primary : .secondary)
                    .disabled(problem != nil)
                    .help(problem ?? "Apply \(preset.name). The image keeps its own exposure measurement.")
                    .contextMenu {
                        Button("Rename") { newName = preset.name; renaming = preset }
                        Button("Duplicate") { model.duplicatePreset(preset) }
                        Button("Export") { export(preset) }
                        Divider()
                        Button("Delete", role: .destructive) { model.deletePreset(preset) }
                    }
            }
        } header: {
            HStack {
                Text("Your presets")
                Spacer()
                Button("Import", action: importPresets).buttonStyle(.link).font(.caption)
            }
        }
        .alert("Rename preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let renaming, !newName.isEmpty { model.renamePreset(renaming, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func export(_ preset: Preset) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(preset.name).json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { model.exportPreset(preset, to: url) }
    }

    private func importPresets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach(model.importPreset) }
    }
}
