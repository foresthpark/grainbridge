import SwiftUI

/// Grain Bridge > Settings (⌘,): what an Open without a stated source develops from.
struct SettingsView: View {
    @AppStorage(ImageSource.defaultsKey) private var defaultSource = ImageSource.raw
    @AppStorage(Updates.Key.consent) private var checksForUpdates = false
    @AppStorage(Updates.Key.includeBeta) private var includesBetaVersions = false

    var body: some View {
        Form {
            // Edit With and Edit In always develop from the editor's TIFF, so the choice only exists with Capture One.
            if Hosts.hasCaptureOne {
                Picker("Open images from", selection: $defaultSource) {
                    ForEach(ImageSource.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text("Raw file: full highlight range from the camera file; Capture One's white balance is matched, other edits are not used. Capture One edit: every edit you made, clipped at white. Applies to ⌘O and Open With; the Scripts menu has an entry for each.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Check for updates at launch", isOn: $checksForUpdates)
            Toggle("Include beta versions", isOn: $includesBetaVersions)
            Text("Grain Bridge asks GitHub for its latest version. Nothing else is sent. Help > Check for updates works either way.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 460)
    }
}
