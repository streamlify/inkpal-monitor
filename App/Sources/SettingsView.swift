import SwiftUI
import ServiceManagement
import MonitorCore

struct SettingsView: View {
    @AppStorage("serverRepoPath") private var serverRepoPath = Defaults.serverRepoPath
    @AppStorage("monitorIntervalHours") private var monitorIntervalHours = Defaults.monitorIntervalHours
    @AppStorage("cloudSyncEnabled") private var cloudSyncEnabled = false
    @AppStorage("databaseURL") private var databaseURL = Defaults.databaseURL
    @AppStorage("firebaseProjectId") private var firebaseProjectId = Defaults.firebaseProjectId
    @AppStorage("serviceAccountEmail") private var serviceAccountEmail = Defaults.serviceAccountEmail
    @AppStorage("dashboardURL") private var dashboardURL = Defaults.dashboardURL
    @AppStorage("errorThreshold") private var errorThreshold = Defaults.errorThreshold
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
            Section("Cloud sync & push") {
                Toggle("Enable cloud sync & push", isOn: $cloudSyncEnabled)
                TextField("Realtime Database URL", text: $databaseURL)
                TextField("Firebase project id", text: $firebaseProjectId)
                TextField("Service account email", text: $serviceAccountEmail)
                TextField("Dashboard URL (Hosting)", text: $dashboardURL)
                Stepper("Error threshold: \(errorThreshold)", value: $errorThreshold, in: 1...1000)
                Text("每次分析后把记录推到 Realtime Database；超阈值错误触发 Web Push。需先 `gcloud auth activate-service-account` 激活该服务账号；iOS 须把 Dashboard「添加到主屏幕」才能收推送。")
                    .font(.caption).foregroundStyle(.secondary)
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
        .frame(width: 460, height: 560)
    }
}
