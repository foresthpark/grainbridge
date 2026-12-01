// Batch apply: one look on every image selected in Capture One, or on every photo a host handed over at once,
// with per-image status.
import SwiftUI

struct BatchSheet: View {
    @Bindable var model: BridgeModel
    @Environment(\.dismiss) private var dismiss
    /// nil applies the current look, else the preset with this id.
    @State private var presetID: UUID?
    @State private var policy = ExposurePolicy.perImage

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isHanded ? "Apply to these photos" : "Apply to the selected images").font(.headline)
            Form {
                Picker("Look", selection: $presetID) {
                    Text("Current look").tag(UUID?.none)
                    ForEach(model.presets.filter { model.presetProblem($0) == nil }) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Exposure", selection: $policy) {
                    ForEach(ExposurePolicy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Text((isHanded ? "Each photo is developed and written back into its file like a single Apply." : "Each image is exported, rendered and added like a single Apply.")
                 + " Grain placement is the same on every image of one size until upstream supports seeding.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(model.batch) { item in
                HStack {
                    Text(item.name)
                    Spacer()
                    stateLabel(item.state)
                }
            }
            .frame(minHeight: 180)

            HStack {
                if !isHanded {
                    Button("Refresh selection") { Task { await model.prepareBatch() } }
                        .disabled(model.isBatchRunning)
                }
                Spacer()
                if model.isBatchRunning {
                    Button("Cancel remaining") { model.cancelBatch() }
                } else {
                    if !failedIDs.isEmpty {
                        Button("Retry failed") { Task { await model.runBatch(look: look, policy: policy, only: failedIDs) } }
                    }
                    Button("Close") { dismiss() }
                    Button("Apply to \(model.batch.count) images") { Task { await model.runBatch(look: look, policy: policy, only: Set(model.batch.map(\.id))) } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.batch.isEmpty)
                }
            }
        }
        .padding(16)
        .frame(width: 520, height: 460)
        .task { if !isHanded { await model.prepareBatch() } }
    }

    /// Photos a host handed over, not Capture One's selection.
    private var isHanded: Bool { model.batch.first?.isHanded ?? false }

    private var look: Look {
        model.presets.first { $0.id == presetID }?.look ?? model.look
    }

    private var failedIDs: Set<String> {
        Set(model.batch.filter { if case .failed = $0.state { true } else { false } }.map(\.id))
    }

    @ViewBuilder
    private func stateLabel(_ state: BatchItem.State) -> some View {
        switch state {
        case .waiting: Text("Waiting").foregroundStyle(.secondary)
        case .working(let step): HStack(spacing: 6) { ProgressView().controlSize(.small); Text(step) }
        case .done: Label(isHanded ? "Written" : "Added", systemImage: "checkmark.circle").foregroundStyle(.green)
        case .failed(let message): Label("Failed", systemImage: "exclamationmark.triangle").foregroundStyle(.red).help(message)
        case .cancelled: Text("Cancelled").foregroundStyle(.secondary)
        }
    }
}
