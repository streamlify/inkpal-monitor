import SwiftUI
import ServiceManagement
import MonitorCore

struct SettingsView: View {
    @AppStorage("serverRepoPath") private var serverRepoPath = Defaults.serverRepoPath
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    var body: some View {
        Form {
            Section("Monitoring") {
                Text("分析每个整点自动运行一次，窗口为最近 1 小时（只看 Slow Stream 与 Error）。")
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
        .frame(width: 460, height: 300)
    }
}
