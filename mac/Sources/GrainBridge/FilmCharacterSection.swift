// "Film character": upstream's own controls beyond film, paper and exposure (IMPLEMENTATION Step 26).
import SwiftUI

struct FilmCharacterSection: View {
    @Bindable var model: BridgeModel
    /// True while a slider moves, so previews render small.
    @Binding var isDragging: Bool
    @State private var isExpanded = false

    var body: some View {
        let film = model.catalog?.stock(model.look.film)
        Section {
            DisclosureGroup("Film character", isExpanded: $isExpanded) {
                groupTitle("Film")
                slider("Halation", help: "Red glow around highlights. Upstream: halation amount.",
                       \.halation, range: FilmCharacter.multiplierRange, format: Self.multiplier)
                slider("Glow", help: "Light scatter inside the emulsion. Upstream: scatter amount.",
                       \.glow, range: FilmCharacter.multiplierRange, format: Self.multiplier)
                slider("Colour separation", help: "Interlayer effects between the colour layers. Upstream: DIR couplers.",
                       \.colourSeparation, range: FilmCharacter.multiplierRange, format: Self.multiplier)
                if film?.rmsGranularity != nil {
                    slider("Grain amount", help: "Coarseness from the film's datasheet. Upstream: RMS granularity.",
                           \.grainAmount, range: FilmCharacter.grainAmountRange, format: Self.multiplier)
                        .disabled(!model.look.grainActive)
                }

                groupTitle("Camera")
                slider("Diffusion", help: "Pro-Mist style filter on the lens. Upstream: camera diffusion filter.",
                       \.diffusion, default: 0, range: FilmCharacter.diffusionRange, step: 0.05,
                       format: { "\(Int(($0 * 100).rounded()))%" })
                if film?.isBW == true { filterPicker }

                if model.look.paper != nil, film?.isBW == false {
                    groupTitle("Print")
                    slider("Print colour Y", help: "Enlarger filtration in Kodak CC units.",
                           \.printYShift, default: 0, range: FilmCharacter.printShiftRange, step: 1, format: Self.ccUnits)
                    slider("Print colour M", help: "Enlarger filtration in Kodak CC units.",
                           \.printMShift, default: 0, range: FilmCharacter.printShiftRange, step: 1, format: Self.ccUnits)
                }

                Button("Reset film character") { model.look.character = nil }
                    .disabled(model.look.character == nil)
            }
        }
    }

    private static func multiplier(_ value: Double) -> String { String(format: "%.2f×", value) }
    private static func ccUnits(_ value: Double) -> String { String(format: "%+.0f CC", value) }

    private func groupTitle(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(.secondary)
    }

    /// A slider over one character field. nil shows `default`; double-clicking the label sets it back to nil.
    private func slider(_ label: String, help: String, _ field: WritableKeyPath<FilmCharacter, Double?>,
                        default fallback: Double = 1, range: ClosedRange<Double>, step: Double = 0.05,
                        format: @escaping (Double) -> String) -> some View {
        let value = Binding<Double>(
            get: { model.look.character?[keyPath: field] ?? fallback },
            set: { newValue in
                var character = model.look.character ?? FilmCharacter()
                character[keyPath: field] = newValue
                model.look.character = character
            })
        return LabeledContent {
            Slider(value: value, in: range, step: step) { isEditing in
                isDragging = isEditing
                if !isEditing { Task { await model.lookChanged() } }
            }
            Text(format(value.wrappedValue))
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)
        } label: {
            Text(label).onTapGesture(count: 2) { model.look.character?[keyPath: field] = nil }
        }
        .help("\(help) Double-click the name to reset.")
    }

    /// B&W contrast filters from the helper's catalog. Exposure opens up by the film's filter factor.
    private var filterPicker: some View {
        Picker("Filter", selection: Binding(get: { model.look.character?.cameraFilter }, set: { key in
            var character = model.look.character ?? FilmCharacter()
            character.cameraFilter = key
            model.look.character = character
        })) {
            Text("None").tag(String?.none)
            ForEach(model.catalog?.colorFilters ?? []) { filter in
                Label { Text(filter.name) } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(hex: filter.colourHex)) }
                    .tag(Optional(filter.id))
            }
        }
        .help("Contrast filter for black and white film. Exposure opens up by the film's filter factor.")
    }
}

private extension Color {
    /// "#rrggbb" from the catalog.
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
