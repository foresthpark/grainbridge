// Batch apply: one look on every image selected in Capture One, with per-image status.
import SwiftUI

struct BatchSheet: View {
    @Bindable var model: BridgeModel
    @Environment(\.dismiss) private var dismiss
    /// nil applies the current look, else the preset with this id.
    @State private var presetID: UUID?
    @State private var policy = ExposurePolicy.perImage

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apply to the selected images").font(.headline)
            Form {
                Picker("Look", selection: $presetID) {
                    Text("Current look").tag(UUID?.none)
                    ForEach(model.presets.filter { model.presetProblem($0) == nil }) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Exposure", selection: $policy) {
                    ForEach(ExposurePolicy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Text("Each image is exported, rendered and added like a single Apply. Grain placement is the same on every image of one size until upstream supports seeding.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(model.batch) { item in
                HStack {
                    Text(item.variant.name)
                    Spacer()
                    stateLabel(item.state)
                }
            }
            .frame(minHeight: 180)

            HStack {
                Button("Refresh selection") { Task { await model.prepareBatch() } }
                    .disabled(model.isBatchRunning)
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
        .task { await model.prepareBatch() }
    }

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
        case .done: Label("Added", systemImage: "checkmark.circle").foregroundStyle(.green)
        case .failed(let message): Label("Failed", systemImage: "exclamationmark.triangle").foregroundStyle(.red).help(message)
        case .cancelled: Text("Cancelled").foregroundStyle(.secondary)
        }
    }
}
