import SwiftUI
import MonitorCore

struct MenuContent: View {
    @Bindable var state: AppState
    var body: some View {
        // .onAppear fires when the dropdown opens → acknowledge the attention alert
        Text(state.summary).onAppear { state.acknowledge() }
        Divider()
        Button("Open Dashboard") { state.openDashboard() }
        if state.cloudDashboardURL != nil {
            Button("Open Cloud Dashboard") { state.openCloudDashboard() }
        }
        Divider()
        Picker("Analysis Tool", selection: $state.analysisTool) {
            ForEach(AnalysisTool.allCases, id: \.self) { tool in
                Text(tool.displayName).tag(tool)
            }
        }
        Picker("Interval", selection: $state.monitorIntervalHours) {
            ForEach(Scheduler.allowedMonitorIntervals, id: \.self) { hours in
                Text("\(hours)h").tag(hours)
            }
        }
        Divider()
        Button("Fetch logs now (no AI)") { state.fetchNow() }
        Button("Analyze now (last 1h)") { state.runNow() }
        Button("Analyze in Terminal") { state.analyzeInTerminal() }
        Divider()
        SettingsLink { Text("Settings…") }
        Button("Quit") { NSApp.terminate(nil) }
    }
}
