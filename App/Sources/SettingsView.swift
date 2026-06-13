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
        Form {
            Stepper("Daily run — hour: \(fireHour)", value: $fireHour, in: 0...23)
            Stepper("Daily run — minute: \(String(format: "%02d", fireMinute))", value: $fireMinute, in: 0...59)
            TextField("Server repo path", text: $serverRepoPath)
            TextField("Deploy-watch checkpoints (minutes, comma-separated)", text: $checkpointOffsets)
            Toggle("Launch at login", isOn: $loginItem)
                .onChange(of: loginItem) { _, on in
                    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                    catch { loginItem = SMAppService.mainApp.status == .enabled }
                }
        }.padding(20).frame(width: 420)
    }
}
