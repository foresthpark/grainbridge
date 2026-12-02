// Port of app/src/Preview.tsx, SlideComparison.tsx and ViewModeSwitch.tsx. The originals are in commit ebfb0c9.
import SwiftUI

struct PreviewCanvas: View {
    enum Mode: String, CaseIterable {
        case result = "Result only", slide = "Slide to compare", sideBySide = "Side by side", grid = "Compare grid"

        var symbol: String {
            switch self {
            case .result: "rectangle"
            case .slide: "rectangle.split.2x1.slash"
            case .sideBySide: "rectangle.split.2x1"
            case .grid: "square.grid.2x2"
            }
        }
    }

    private struct OriginalKey: Equatable {
        let image: ObjectIdentifier?
        let ev: Double
    }

    let model: BridgeModel
    @Binding var isComparing: Bool
    @State private var mode = Mode.result
    @State private var dividerFraction = 0.5
    /// The original with the locked EV applied, remade only when the original or the metering changes.
    @State private var shownOriginal: CGImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let image = model.image, let original = shownOriginal ?? model.original {
            VStack(spacing: 8) {
                controls
                pictures(original: original, aspect: CGFloat(image.width) / CGFloat(image.height))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomTrailing) { loupePanel }
            }
            .padding(12)
            .onChange(of: model.gridRequest) { mode = .grid }
            .task(id: OriginalKey(image: model.original.map(ObjectIdentifier.init), ev: model.originalEV)) {
                shownOriginal = model.original.map { Frame.exposed($0, ev: model.originalEV) }
            }
        } else {
            Text(Hosts.emptyStateText(captureOne: Hosts.hasCaptureOne, lightroom: Hosts.hasLightroomClassic))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        HStack {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Image(systemName: $0.symbol).help($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Text("Hold to compare (\\)")
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(isComparing ? Color.accentColor.opacity(0.3) : Color.secondary.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 6))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in isComparing = true }
                    .onEnded { _ in isComparing = false })
                .opacity(mode == .result && model.preview != nil ? 1 : 0.4)
                .disabled(mode != .result || model.preview == nil)

            if mode == .result {
                Picker("Zoom", selection: Binding(get: { model.zoom }, set: { level in Task { await model.setZoom(level) } })) {
                    ForEach(BridgeModel.zoomLevels, id: \.self) { Text($0 == 1 ? "Fit" : "\(Int($0))×").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Zoom renders a larger preview, so detail is real, not enlarged")
            }

            Button { Task { await model.addSnapshot() } } label: { Label("Pin look", systemImage: "pin") }
                .help("Adds the current look to the compare grid for this image")
                .disabled(!model.canAddSnapshot)

            Toggle(isOn: Binding(get: { model.loupe != nil }, set: { show in
                if show { Task { await model.showLoupe(at: CGPoint(x: 0.5, y: 0.5)) } } else { model.hideLoupe() }
            })) { Label("Grain loupe", systemImage: "plus.magnifyingglass") }
                .toggleStyle(.button)
                .help("Shows a 100% crop. Click the photo to move it.")
                .disabled(model.preview == nil)

            Spacer()
            if model.isRendering {
                ProgressView().controlSize(.small)
                Text("Rendering").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func pictures(original: CGImage, aspect: CGFloat) -> some View {
        if let preview = model.displayedPreview {
            switch mode {
            case .result:
                zoomed(picture(isComparing ? original : preview, label: isComparing ? "Original" : "Film"), aspect: aspect)
            case .sideBySide:
                HStack(spacing: 8) {
                    picture(original, label: "Original")
                    picture(preview, label: "Film")
                }
            case .slide:
                slide(original: original, preview: preview, aspect: aspect)
            case .grid:
                ScrollView { CompareGrid(model: model, preview: preview) { mode = .result } }
            }
        } else {
            // Until the first film render arrives there is nothing to compare against.
            picture(original, label: "Original")
        }
    }

    private func picture(_ image: CGImage, label: String) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay(alignment: .topLeading) { badge(label) }
            .overlay { loupeTarget }
    }

    /// Fit, or the photo at `model.zoom` times its fitted size inside a scroll view.
    @ViewBuilder
    private func zoomed(_ content: some View, aspect: CGFloat) -> some View {
        if model.zoom == 1 {
            content
        } else {
            GeometryReader { geometry in
                let fitWidth = min(geometry.size.width, geometry.size.height * aspect)
                ScrollView([.horizontal, .vertical]) {
                    content.frame(width: fitWidth * model.zoom, height: fitWidth * model.zoom / aspect)
                }
                .defaultScrollAnchor(.center)
            }
        }
    }

    /// Marks the loupe's crop on the photo; a click moves the loupe there.
    @ViewBuilder
    private var loupeTarget: some View {
        if let loupe = model.loupe, let image = model.image {
            GeometryReader { geometry in
                let scale = geometry.size.width / CGFloat(image.width)
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let center = CGPoint(x: location.x / geometry.size.width, y: location.y / geometry.size.height)
                        Task { await model.showLoupe(at: center) }
                    }
                Rectangle()
                    .stroke(.white, lineWidth: 1)
                    .shadow(radius: 1)
                    .frame(width: loupe.rect.width * scale, height: loupe.rect.height * scale)
                    .offset(x: loupe.rect.minX * scale, y: loupe.rect.minY * scale)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The crop at 100%: one image pixel per screen pixel. Hold to compare shows its original.
    @ViewBuilder
    private var loupePanel: some View {
        if let loupe = model.loupe, let film = loupe.film {
            let original = loupe.original.map { Frame.exposed($0, ev: model.originalEV) }
            let showsOriginal = isComparing && original != nil
            Image(decorative: showsOriginal ? original! : film, scale: displayScale)
                .overlay(alignment: .topLeading) { badge(showsOriginal ? "Original 100%" : model.effectiveStrength < 1 ? "Film 100%, full strength" : "Film 100%") }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(radius: 6)
                .padding(12)
                .allowsHitTesting(false)
        }
    }

    /// Original left of the divider, film right. Drag anywhere on the image to move it.
    private func slide(original: CGImage, preview: CGImage, aspect: CGFloat) -> some View {
        GeometryReader { geometry in
            let dividerX = geometry.size.width * dividerFraction
            ZStack(alignment: .topLeading) {
                Image(decorative: preview, scale: 1).resizable()
                Image(decorative: original, scale: 1).resizable()
                    .mask(alignment: .leading) { Rectangle().frame(width: dividerX) }
                Rectangle().fill(.white).frame(width: 2).offset(x: dividerX - 1)
                badge("Original")
                badge("Film").frame(maxWidth: .infinity, alignment: .trailing)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                dividerFraction = min(max(drag.location.x / geometry.size.width, 0), 1)
            })
        }
        .aspectRatio(aspect, contentMode: .fit)
    }

    private func badge(_ label: String) -> some View {
        Text(label)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(.white)
            .padding(8)
    }
}
