import AppKit
import SwiftUI

@main
struct GrainBridgeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = BridgeModel()

    var body: some Scene {
        Window("Grain Bridge", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 1000, minHeight: 640)
                .task {
                    await model.start()
                    model.noteLaunch()
                    await model.checkForUpdates(manual: false)
                }
                // Capture One's Scripts menu sends grainbridge://open-selected?source=raw or ?source=edit.
                // Its right-click Open With hands over the original file: that image is the selection, so it opens
                // with the default source from Settings. Edit With hands over a TIFF it just made, which Apply
                // then writes into (EditWith.swift).
                .onOpenURL { url in
                    if url.isFileURL {
                        NSApp.activate()
                        Task {
                            await model.start()
                            await model.openHandedFile(url)
                        }
                        return
                    }
                    switch url.host {
                    case "open-selected":
                        NSApp.activate()
                        let source = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                            .first { $0.name == "source" }?.value.flatMap(ImageSource.init)
                        Task {
                            await model.start()
                            await model.openSelected(source: source)
                        }
                    case "apply":
                        Task { await model.quickApply(url: url) }
                    default:
                        break
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.stop()
                }
        }
        .commands {
            LookCommands(model: model)
            CommandGroup(replacing: .help) {
                Button("Keyboard shortcuts", action: showKeyboardMap)
                Button("Copy diagnostics") { Task { await model.copyDiagnostics() } }
                Button("Check for updates…") { Task { await model.checkForUpdates(manual: true) } }
            }
            CommandGroup(replacing: .appInfo) {
                Button("About Grain Bridge", action: showAbout)
                Button("Show licences") {
                    if let folder = Bundle.main.resourceURL?.appendingPathComponent("licenses") { NSWorkspace.shared.open(folder) }
                }
            }
        }
        Settings { SettingsView() }
        // Quick apply from the menu bar: a preset on the selection, without using the window.
        // Quick apply works on Capture One's selection, so it has no menu without Capture One.
        MenuBarExtra("Grain Bridge", systemImage: "camera.filters", isInserted: .constant(Hosts.hasCaptureOne)) {
            if model.isBatchRunning {
                Text(model.batch.first { if case .working = $0.state { true } else { false } }?.name ?? "Applying")
                Button("Cancel remaining") { model.cancelBatch() }
            } else {
                let usable = model.presets.filter { model.presetProblem($0) == nil }
                if usable.isEmpty { Text("Save a preset to quick apply it") }
                ForEach(usable) { preset in
                    Button("Apply \(preset.name) to selection") { Task { await model.quickApply(preset) } }
                }
            }
            if let status = model.status { Divider(); Text(status) }
        }
    }
}

private func showKeyboardMap() {
    let alert = NSAlert()
    alert.messageText = "Keyboard shortcuts"
    alert.informativeText = (Hosts.hasCaptureOne ? "⌘O  Open the image selected in Capture One\n" : "") + """
    \\  Hold to see the original
    ↑ ↓  Move through the film stocks (click the list first)
    Return  Apply
    ⌘Z  ⇧⌘Z  Undo or redo a look change
    ⌘B  Swap with the previous look
    ⌘[  ⌘]  Previous or next paper
    ⌘1  ⌘2  ⌘3  Film format 135, 645 / 6×6, 6×7
    ⌘G  Grain on or off
    ⌘P  Pin to the compare grid
    ⇧⌘P  Compare papers
    ⇧⌘E  Export the compare grid
    ⌘D  Add or remove the film from favourites
    ⌘I  Show or hide About this film
    Click the photo  Move the grain loupe (when it is on)
    """
    alert.runModal()
}

/// Attribution required by CLAUDE.md non-negotiable 5 and HANDOFF §10.
private func showAbout() {
    let credits = """
    Film modeling powered by spektrafilm by Andrea Volpato (GPL-3.0; profiles CC BY-SA 4.0).
    GPU engine: Negs by Noah Haasis, with contributions from yosoyelchris, built on spektrafilm-rs by turbasvin (GPL-3.0).
    Additional film profiles: Negs-built profiles by Noah Haasis; Fotufilm profiles by MUAStudio Inc. (both CC BY-SA 4.0).
    Raw decoding: rawler and LibRaw (LGPL-2.1; LibRaw also CDDL-1.0).
    Grain Bridge is free software under the GPL-3.0. Licence texts: Grain Bridge > Show licences.
    """
    NSApp.orderFrontStandardAboutPanel(options: [
        .applicationName: "Grain Bridge",
        .credits: NSAttributedString(string: credits, attributes: [.font: NSFont.systemFont(ofSize: 11)]),
    ])
}

/// Closing the window quits, so the helper and the cached exports never outlive it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
