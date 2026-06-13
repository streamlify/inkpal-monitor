import SwiftUI
import ServiceManagement
import MonitorCore

struct SettingsView: View {
    @AppStorage("fireHour") private var fireHour = Defaults.fireHour
    @AppStorage("fireMinute") private var fireMinute = Defaults.fireMinute
    @AppStorage("serverRepoPath") private var serverRepoPath = Defaults.serverRepoPath
    @AppStorage("checkpointOffsets") private var checkpointOffsets = Defaults.checkpointOffsetsMinutes.map(String.init).joined(separator: ",")
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    var body: some View {
        // grouped form style keeps labels short on the left and controls on the right within rounded sections —
        // avoids the right-aligned single-column layout that clipped long labels in a fixed-width window
        Form {
            Section("Daily analysis") {
                Stepper("Hour: \(fireHour)", value: $fireHour, in: 0...23)
                Stepper("Minute: \(String(format: "%02d", fireMinute))", value: $fireMinute, in: 0...59)
            }
            Section("Deploy watch") {
                TextField("Checkpoints", text: $checkpointOffsets)
                Text("Minutes after deploy, comma-separated · e.g. 5,10,30,60,240")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Server") {
                TextField("Repo path", text: $serverRepoPath, axis: .vertical)
                    .lineLimit(1...3)
            }
            Section {
                Toggle("Launch at login", isOn: $loginItem)
                    .onChange(of: loginItem) { _, on in
                        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                        catch { loginItem = SMAppService.mainApp.status == .enabled }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 420)
    }
}
