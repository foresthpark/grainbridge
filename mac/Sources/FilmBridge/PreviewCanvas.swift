// Port of app/src/Preview.tsx, SlideComparison.tsx and ViewModeSwitch.tsx.
import SwiftUI

struct PreviewCanvas: View {
    enum Mode: String, CaseIterable {
        case result = "Result only", slide = "Slide to compare", sideBySide = "Side by side"

        var symbol: String {
            switch self {
            case .result: "rectangle"
            case .slide: "rectangle.split.2x1.slash"
            case .sideBySide: "rectangle.split.2x1"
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

    var body: some View {
        if let image = model.image, let original = shownOriginal ?? model.original {
            VStack(spacing: 8) {
                controls
                pictures(original: original, aspect: CGFloat(image.width) / CGFloat(image.height))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(12)
            .task(id: OriginalKey(image: model.original.map(ObjectIdentifier.init), ev: model.originalEV)) {
                shownOriginal = model.original.map { Frame.exposed($0, ev: model.originalEV) }
            }
        } else {
            Text("Select an image in Capture One, then choose Open selected image.")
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

            Spacer()
            if model.isRendering {
                ProgressView().controlSize(.small)
                Text("Rendering").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func pictures(original: CGImage, aspect: CGFloat) -> some View {
        if let preview = model.preview {
            switch mode {
            case .result:
                picture(isComparing ? original : preview, label: isComparing ? "Original" : "Film")
            case .sideBySide:
                HStack(spacing: 8) {
                    picture(original, label: "Original")
                    picture(preview, label: "Film")
                }
            case .slide:
                slide(original: original, preview: preview, aspect: aspect)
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
