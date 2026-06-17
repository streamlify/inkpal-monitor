import SwiftUI
import MonitorCore

struct MenuContent: View {
    @Bindable var state: AppState
    var body: some View {
        // .onAppear fires when the dropdown opens → acknowledge the attention alert
        Text(state.summary).onAppear { state.acknowledge() }
        Divider()
        Button("Open Dashboard") { state.openDashboard() }
        Divider()
        Button("Analyze now (last 1h)") { state.runNow() }
        Button("Analyze in Terminal") { state.analyzeInTerminal() }
        Divider()
        SettingsLink { Text("Settings…") }
        Button("Quit") { NSApp.terminate(nil) }
    }
}
