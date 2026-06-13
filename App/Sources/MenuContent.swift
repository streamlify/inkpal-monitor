import SwiftUI
import MonitorCore

struct MenuContent: View {
    @Bindable var state: AppState
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        // .onAppear fires when the dropdown opens → acknowledge the attention alert + refresh the watch list
        Text(state.summary).onAppear { state.acknowledge(); state.refreshActiveWatches() }
        Divider()
        Button("Open Dashboard") { state.openDashboard() }
        Divider()
        Button("Analyze now (1h)") { state.runNow(hours: 1) }
        Button("Analyze now (8h)") { state.runNow(hours: 8) }
        Button("Analyze now (24h)") { state.runNow(hours: 24) }
        Menu("Analyze in Terminal") {
            Button("1h window") { state.analyzeInTerminal(hours: 1) }
            Button("8h window") { state.analyzeInTerminal(hours: 8) }
            Button("24h window") { state.analyzeInTerminal(hours: 24) }
        }
        Divider()
        Button("Start deploy watch…") {
            Task {
                await state.beginDeployWatch()
                if !state.revisionChoices.isEmpty { openWindow(id: "revPicker") }
            }
        }
        // one Cancel row per active deploy watch (multiple deploys can be watched concurrently)
        ForEach(state.activeWatches, id: \.id) { w in
            Button("Cancel watch: \(w.shortRev) (\(w.firedOffsets.count)/\(w.offsetsMinutes.count))") {
                state.cancelDeployWatch(w.id)
            }
        }
        Divider()
        SettingsLink { Text("Settings…") }
        Button("Quit") { NSApp.terminate(nil) }
    }
}
