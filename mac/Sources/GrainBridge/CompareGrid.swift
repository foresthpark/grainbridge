// The compare grid: the current look and the pinned snapshots side by side, all at the image's locked EV.
import SwiftUI

struct CompareGrid: View {
    @Bindable var model: BridgeModel
    let preview: CGImage
    /// Leaves the grid for the single photo (Done, or Esc).
    let exit: () -> Void

    @State private var hovered: UUID?
    @AppStorage(CompareGrid.columnsKey) private var chosenColumns = CompareGrid.defaultColumns

    static let columnsKey = "compareColumns"
    static let defaultColumns = 3
    static let columnChoices = [2, 3, 4]

    /// The selected pin's button: it keeps that look and goes back to the single photo.
    static func confirmTitle(among looks: [Look]) -> String {
        let comparingPapers = Set(looks.map(\.film)).count == 1 && Set(looks.map(\.paper)).count > 1
        return comparingPapers ? "Use this paper" : "Use this look"
    }

    static func countText(pinned: Int) -> String { "Comparing \(pinned + 1) looks: current and \(pinned) pinned" }

    /// The chosen columns, within the picker's choices, and never more than there are cells.
    static func columnCount(chosen: Int, cells: Int) -> Int {
        min(min(max(chosen, columnChoices.first!), columnChoices.last!), max(cells, 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            grid
        }
        .onExitCommand(perform: exit)
    }

    /// How many looks are in the grid, the column choice, and export.
    private var header: some View {
        HStack {
            if !model.snapshots.isEmpty {
                Text(Self.countText(pinned: model.snapshots.count)).foregroundStyle(.secondary)
            }
            Spacer()
            if !model.snapshots.isEmpty {
                Picker("Columns", selection: $chosenColumns) {
                    ForEach(Self.columnChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .help("Looks per row")
                Button("Export grid…") { model.exportGrid() }
                    .disabled(!model.canExportGrid)
                    .help("Save the grid as one JPEG, each look with its name (⇧⌘E)")
            }
            Button("Done", action: exit)
                .keyboardShortcut(.cancelAction)
                .help("Back to the single photo. Pinned looks stay pinned (Esc)")
        }
    }

    private var grid: some View {
        let looks = [model.look] + model.snapshots.map(\.look)
        let count = Self.columnCount(chosen: chosenColumns, cells: looks.count)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
        return LazyVGrid(columns: columns, spacing: 8) {
            cell(showsLoupe ? model.loupe?.film ?? preview : preview, look: model.look, among: looks, badge: "Current",
                 outline: nil, confirm: nil)
            ForEach(model.snapshots) { snapshot in
                let isSelected = snapshot.look == model.look
                Group {
                    if let frame = showsLoupe ? snapshot.loupeFrame : snapshot.frame {
                        cell(showsLoupe ? frame : model.blended(frame, strength: snapshot.look.strength), look: snapshot.look,
                             among: looks, badge: isSelected ? "Selected" : nil,
                             outline: isSelected ? Color.accentColor : hovered == snapshot.id ? Color.secondary : nil,
                             confirm: isSelected ? Self.confirmTitle(among: looks) : nil)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .contentShape(Rectangle())
                .onHover { inside in hovered = inside ? snapshot.id : (hovered == snapshot.id ? nil : hovered) }
                .onTapGesture { model.restoreSnapshot(snapshot) }
                .contextMenu { Button("Remove from grid", role: .destructive) { model.removeSnapshot(snapshot) } }
                .help(isSelected ? "This is the look in use" : "Click to use this look")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .overlay {
            if model.snapshots.isEmpty {
                Text("Pin looks to compare them here. Up to \(BridgeModel.maxSnapshots).")
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    /// With the loupe on, every cell shows the same 100% crop: zoom and position stay in step across looks.
    private var showsLoupe: Bool { model.loupe?.film != nil }

    /// A look's frame with its caption (what differs between the cells first), a badge for the current look or the
    /// selected pin, and an outline for the selected (accent) or hovered (grey) pin.
    private func cell(_ image: CGImage, look: Look, among looks: [Look], badge: String?, outline: Color?,
                      confirm: String?) -> some View {
        let caption = look.gridCaption(in: model.catalog, among: looks)
        return Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(caption.primary).font(.callout.weight(.semibold))
                    if !caption.secondary.isEmpty { Text(caption.secondary).font(.caption).opacity(0.8) }
                }
                .lineLimit(2)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.white)
                .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if let badge {
                    Label(badge, systemImage: badge == "Selected" ? "checkmark.circle.fill" : "eye")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badge == "Selected" ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.black.opacity(0.6)),
                                    in: Capsule())
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let confirm {
                    Button(confirm, systemImage: "checkmark", action: exit)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Keep this look and go back to the single photo. Pinned looks stay pinned.")
                        .padding(6)
                }
            }
            .overlay { if let outline { RoundedRectangle(cornerRadius: 2).stroke(outline, lineWidth: 2) } }
    }
}
