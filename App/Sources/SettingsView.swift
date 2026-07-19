import SwiftUI
import ServiceManagement
import MonitorCore

struct SettingsView: View {
    @AppStorage("serverRepoPath") private var serverRepoPath = Defaults.serverRepoPath
    @AppStorage("monitorIntervalHours") private var monitorIntervalHours = Defaults.monitorIntervalHours
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    var body: some View {
        Form {
            Section("Monitoring") {
                Picker("Monitor interval", selection: $monitorIntervalHours) {
                    ForEach(Scheduler.allowedMonitorIntervals, id: \.self) { hours in
                        Text("\(hours) hour\(hours == 1 ? "" : "s")").tag(hours)
                    }
                }
                Text("00:00–08:00 自动暂停小时监控，并在 08:00 后一次性补齐缺失小时。")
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
        .frame(width: 460, height: 340)
    }
}
