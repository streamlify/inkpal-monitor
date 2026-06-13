import SwiftUI
import MonitorCore

struct MenuContent: View {
    @Bindable var state: AppState
    var body: some View {
        // .onAppear fires when the dropdown opens → acknowledge the attention alert
        Text(state.summary).onAppear { state.acknowledge() }
        Divider()
        Button("Analyze now (1h)") { state.runNow(hours: 1) }
        Button("Analyze now (8h)") { state.runNow(hours: 8) }
        Button("Analyze now (24h)") { state.runNow(hours: 24) }
        Divider()
        Button("Start deploy watch…") { state.beginDeployWatch() }
        Button("Open Dashboard") { state.openDashboard() }
        Divider()
        SettingsLink { Text("Settings…") }
        Button("Quit") { NSApp.terminate(nil) }
    }
}
