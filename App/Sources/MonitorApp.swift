import SwiftUI
import AppKit
import MonitorCore

@main
struct MonitorApp: App {
    @State private var state = AppState()
    var body: some Scene {
        MenuBarExtra {
            MenuContent(state: state)
        } label: {
            // Build the icon as a template NSImage sized via SymbolConfiguration(pointSize:) —
            // the reliable menu-bar sizing technique (cf. MacInputFix). SwiftUI's .font/.imageScale
            // on a label Image does not reliably size the status item.
            Image(nsImage: Self.statusIcon(state.iconName))
        }
        // Standalone window for revision selection — a menu-bar menu can't present a sheet.
        WindowGroup(id: "revPicker") { RevisionPicker(state: state) }
            .windowResizability(.contentSize)
        Settings { SettingsView() }
    }

    static func statusIcon(_ name: String) -> NSImage {
        let base = NSImage(systemSymbolName: name, accessibilityDescription: "InkPal Monitor")
            ?? NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)!
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let img = base.withSymbolConfiguration(cfg) ?? base
        img.isTemplate = true
        return img
    }
}
