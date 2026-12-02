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
            cell(showsLoupe ? model.loupe?.film ?? preview : preview, look: model.look, among: looks, role: .current)
            ForEach(model.snapshots) { snapshot in
                let isSelected = snapshot.look == model.look
                Group {
                    if let frame = showsLoupe ? snapshot.loupeFrame : snapshot.frame {
                        cell(frame, look: snapshot.look, among: looks,
                             role: isSelected ? .selected : .pinned(isHovered: hovered == snapshot.id))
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

    /// Which cell this is: the current look, the pin in use, or another pin.
    private enum Role: Equatable {
        case current, selected
        case pinned(isHovered: Bool)
    }

    /// A look's frame with its caption (what differs between the cells first), a badge for the current look or the
    /// selected pin, an outline for the selected (accent) or hovered (grey) pin, and the selected pin's confirm button.
    private func cell(_ image: CGImage, look: Look, among looks: [Look], role: Role) -> some View {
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
                switch role {
                case .current: badge("Current", icon: "eye", fill: AnyShapeStyle(.black.opacity(0.6)))
                case .selected: badge("Selected", icon: "checkmark.circle.fill", fill: AnyShapeStyle(Color.accentColor))
                case .pinned: EmptyView()
                }
            }
            .overlay(alignment: .topTrailing) {
                if role == .selected {
                    Button(Self.confirmTitle(among: looks), systemImage: "checkmark", action: exit)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Keep this look and go back to the single photo. Pinned looks stay pinned.")
                        .padding(6)
                }
            }
            .overlay {
                switch role {
                case .selected: RoundedRectangle(cornerRadius: 2).stroke(Color.accentColor, lineWidth: 2)
                case .pinned(isHovered: true): RoundedRectangle(cornerRadius: 2).stroke(Color.secondary, lineWidth: 2)
                default: EmptyView()
                }
            }
    }

    private func badge(_ title: String, icon: String, fill: AnyShapeStyle) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(fill, in: Capsule())
            .foregroundStyle(.white)
            .padding(6)
    }
}
