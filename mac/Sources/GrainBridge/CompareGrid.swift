// The compare grid: the current look and the pinned snapshots side by side, all at the image's locked EV.
import SwiftUI

struct CompareGrid: View {
    @Bindable var model: BridgeModel
    let preview: CGImage

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: model.snapshots.isEmpty ? 1 : 2)
        LazyVGrid(columns: columns, spacing: 8) {
            cell(showsLoupe ? model.loupe?.film ?? preview : preview, title: "Current: \(describe(model.look))", isCurrent: true)
            ForEach(model.snapshots) { snapshot in
                Group {
                    if let frame = showsLoupe ? snapshot.loupeFrame : snapshot.frame {
                        cell(showsLoupe ? frame : model.blended(frame, strength: snapshot.look.strength),
                             title: describe(snapshot.look), isCurrent: snapshot.look == model.look)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .onTapGesture { model.restoreSnapshot(snapshot) }
                .contextMenu { Button("Remove from grid", role: .destructive) { model.removeSnapshot(snapshot) } }
                .help("Click to use this look")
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

    private func cell(_ image: CGImage, title: String, isCurrent: Bool) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .overlay { if isCurrent { RoundedRectangle(cornerRadius: 2).stroke(Color.accentColor, lineWidth: 2) } }
    }

    /// Film, paper and exposure offset: what tells two pinned looks apart.
    private func describe(_ look: Look) -> String {
        let film = model.catalog?.stock(look.film)?.name ?? look.film
        let paper = look.paper.flatMap { model.catalog?.stock($0)?.name }
        let ev = look.exposureEV == 0 ? "" : String(format: ", %+.1f EV", look.exposureEV)
        return [film, paper].compactMap { $0 }.joined(separator: " on ") + ev
    }
}
