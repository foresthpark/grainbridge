import AppKit
import SwiftUI

@main
struct FilmBridgeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = BridgeModel()

    var body: some Scene {
        Window("Film Bridge", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 1000, minHeight: 640)
                .task { await model.start() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.stop()
                }
        }
    }
}

/// Closing the window quits, so the helper and the cached exports never outlive it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
