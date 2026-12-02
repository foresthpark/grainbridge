// Port of app/src/Adjustments.tsx. The originals are in commit ebfb0c9.
import SwiftUI

struct Adjustments: View {
    @Bindable var model: BridgeModel
    /// True while the exposure slider moves, so previews render small.
    @Binding var isDragging: Bool
    @State private var isNamingPreset = false
    @State private var presetName = ""

    /// Long edge of the film frame in mm. 645 and 6×6 share a long edge in the engine.
    private static let formats: [(label: String, longEdgeMM: Double)] = [("135", 36), ("645 / 6×6", 56), ("6×7", 70)]
    private static let exposureRangeEV = -2.0...2.0

    var body: some View {
        Form {
            strengthControl
            // A handed TIFF has one source: the host's pixels.
            if let image = model.image, image.handedTIFF == nil {
                // Opens the image selected in Capture One again from the other source.
                Picker("Develop from", selection: Binding(get: { image.source },
                                                          set: { source in Task { await model.openSelected(source: source) } })) {
                    ForEach(ImageSource.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(model.isOpening || model.isApplying)
                if let note = image.whiteBalanceNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }

            if model.look.paper != nil, let catalog = model.catalog, let film = catalog.stock(model.look.film) {
                // A paper's development time is its own, so a new paper starts at its default.
                Picker("Print paper", selection: Binding(get: { model.look.paper }, set: { paper in
                    var look = model.look
                    look.paper = paper
                    look.printDevelopmentMinutes = nil
                    model.look = look
                })) {
                    ForEach(catalog.papers(for: film)) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            developmentControls

            Picker("Film format", selection: $model.look.formatLongEdgeMM) {
                ForEach(Self.formats, id: \.longEdgeMM) { Text($0.label).tag($0.longEdgeMM) }
            }
            .pickerStyle(.segmented)
            Text("Larger formats show finer grain.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Metering", selection: $model.look.metering) {
                ForEach(Metering.allCases, id: \.self) { Text(label(for: $0)).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(hint(for: model.look.metering))
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.image != nil {
                Label(String(format: "Exposure locked at %+.2f EV for this image. The slider adds to it.", model.originalEV),
                      systemImage: "lock")
                    .font(.caption)
                    .help("Measured once per image and metering, so every stock and every Apply uses the same exposure")
            }

            LabeledContent("Exposure") {
                Slider(value: $model.look.exposureEV, in: Self.exposureRangeEV, step: 0.1) { isEditing in
                    isDragging = isEditing
                    if !isEditing { Task { await model.lookChanged() } }
                }
                Text(String(format: "%+.1f EV", model.look.exposureEV))
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }

            Toggle("Grain", isOn: $model.look.grainActive)

            FilmCharacterSection(model: model, isDragging: $isDragging)

            Button("Save as preset") {
                presetName = model.catalog?.stock(model.look.film)?.name ?? ""
                isNamingPreset = true
            }
            .disabled(model.catalog == nil)
        }
        .formStyle(.grouped)
        .alert("Save as preset", isPresented: $isNamingPreset) {
            TextField("Name", text: $presetName)
            Button("Save") { if !presetName.isEmpty { model.saveCurrentLookAsPreset(named: presetName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keeps the film, paper, development, format, metering, exposure, grain and film character.")
        }
    }

    /// Strength mixes the film with the photo as the editor handed it over, so it exists only for Edit With and Edit In.
    @ViewBuilder private var strengthControl: some View {
        let strength = Binding(get: { model.look.strength ?? 1 }, set: { model.look.strength = $0 })
        if model.image?.handedTIFF != nil {
            LabeledContent {
                Slider(value: strength, in: Look.strengthRange, step: 0.01) { isEditing in
                    isDragging = isEditing
                    if !isEditing { Task { await model.lookChanged() } }
                }
                Text("\(Int((strength.wrappedValue * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            } label: {
                Text("Strength").onTapGesture(count: 2) { model.look.strength = nil }
            }
            .help("How much of the film look goes over your edit. Grain stays at full strength. Double-click the name to reset.")
        } else if model.image != nil, let saved = model.look.strength, saved < 1 {
            Text("Strength \(Int((saved * 100).rounded()))% is saved but only applies to photos sent with Edit With or Edit In.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// How long the film and the paper develop, for B&W stocks measured at several times.
    @ViewBuilder private var developmentControls: some View {
        let film = model.catalog?.stock(model.look.film)
        let paper = model.look.paper.flatMap { model.catalog?.stock($0) }
        if let film, film.hasDevelopmentChoice {
            DevelopmentPicker(title: "Development", times: film.developmentTimes, minutes: $model.look.filmDevelopmentMinutes)
        }
        if let paper, paper.hasDevelopmentChoice {
            DevelopmentPicker(title: "Print development", times: paper.developmentTimes, minutes: $model.look.printDevelopmentMinutes)
        }
        if film?.hasDevelopmentChoice == true || paper?.hasDevelopmentChoice == true {
            Text("Longer development gives more contrast and density.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func label(for metering: Metering) -> String {
        switch metering {
        case .subject: "Subject"
        case .balanced: "Balanced"
        case .highlights: "Highlights"
        }
    }

    private func hint(for metering: Metering) -> String {
        switch metering {
        case .subject: "Brightens the centre of the frame. Upstream's default."
        case .balanced: "Averages the whole frame."
        case .highlights: "Protects bright areas. The rest of the image gets darker."
        }
    }
}

/// "Stock default", then each time the stock was measured at. The catalog does not say which time is the default.
private struct DevelopmentPicker: View {
    let title: String
    let times: [Double]
    @Binding var minutes: Double?

    var body: some View {
        Picker(title, selection: $minutes) {
            Text("Stock default").tag(Double?.none)
            ForEach(times, id: \.self) { Text("\($0.formatted()) min").tag(Optional($0)) }
        }
    }
}
