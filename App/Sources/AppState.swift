import AppKit
import SwiftUI
import MonitorCore

@MainActor @Observable
final class AppState {
    enum Phase { case idle, running, attention }
    var phase: Phase = .idle
    var attentionAcknowledged = false   // true once the user opened the menu for the current attention alert
    var summary = "No runs yet"
    var serverPort: UInt16? = nil

    @ObservationIgnored @AppStorage("fireHour") var fireHour = Defaults.fireHour
    @ObservationIgnored @AppStorage("fireMinute") var fireMinute = Defaults.fireMinute
    @ObservationIgnored @AppStorage("serverRepoPath") var serverRepoPath = Defaults.serverRepoPath

    @ObservationIgnored private let gate = JobGate()
    @ObservationIgnored private var server: APIServer?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastScheduledRun: Date? {
        get { UserDefaults.standard.object(forKey: "lastScheduledRun") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "lastScheduledRun") }
    }

    var iconName: String {
        switch phase {
        case .running: "arrow.triangle.2.circlepath"
        // attention warns once; after the user opens the menu it reverts to normal (no permanent nag)
        case .attention: attentionAcknowledged ? "chart.bar" : "exclamationmark.triangle.fill"
        case .idle: "chart.bar"
        }
    }

    /// Called when the menu bar dropdown opens — dismisses the attention triangle.
    func acknowledge() { if phase == .attention { attentionAcknowledged = true } }

    init() {
        Paths.ensureDirs()
        startServer()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkCatchUp() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            ProcessRegistry.shared.terminateAll()
        }
        Task { await preflight(); if phase != .attention { refreshSummary(); checkCatchUp() } }
    }

    private func startServer() {
        let webRoot = Self.resolveWebRoot()
        let s = APIServer(webRoot: webRoot, runsDir: Paths.runsDir, watchDir: Paths.watchDir)
        server = s
        serverPort = try? s.start()
    }
    static func resolveWebRoot() -> URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("web"),
           FileManager.default.fileExists(atPath: r.appendingPathComponent("index.html").path) { return r }
        return URL(fileURLWithPath: ("~/Documents/Develop/Experiment/super-monitor/web" as NSString).expandingTildeInPath)
    }

    private func preflight() async {
        let runner = ProcessCommandRunner(extraEnv: ProcessCommandRunner.gcloudEnv, registry: .shared)
        if !(await runner.run("claude", ["--version"], stdin: nil, cwd: nil, timeout: 20)).ok {
            phase = .attention; summary = "claude CLI unavailable — check install & login"
        } else if !(await runner.run("gcloud", ["auth", "print-access-token"], stdin: nil, cwd: nil, timeout: 30)).ok {
            phase = .attention; summary = "gcloud not authenticated — run gcloud auth login"
        }
    }

    func tick() {
        if Scheduler.isDue(now: Date(), hour: fireHour, minute: fireMinute, lastScheduledRun: lastScheduledRun) {
            run(hours: 24, trigger: "scheduled")
        }
    }
    func checkCatchUp() {
        if Scheduler.shouldCatchUp(lastScheduledRun: lastScheduledRun, now: Date()) { run(hours: 24, trigger: "catchup") }
    }
    func runNow(hours: Int) { run(hours: hours, trigger: "manual") }
    var dashboardURL: URL? { serverPort.map { URL(string: "http://127.0.0.1:\($0)/")! } }
    func openDashboard() { if let u = dashboardURL { NSWorkspace.shared.open(u) } }

    func beginDeployWatch() {}   // Task 11 replaces this stub

    private func run(hours: Int, trigger: String) {
        guard phase != .running else {
            if trigger == "manual" { summary = "Busy — please wait…" }
            return
        }
        Task {
            guard await gate.tryAcquire() else { if trigger == "manual" { summary = "Busy — please wait…" }; return }
            defer { Task { await gate.release() } }
            phase = .running; summary = "Analyzing… (\(hours)h window)"
            let before = RunStore.latestRunSummary(dir: Paths.runsDir)?.id
            let job = ClaudeJob(runner: ProcessCommandRunner(extraEnv: ProcessCommandRunner.gcloudEnv, registry: .shared), serverRepoPath: serverRepoPath)
            let o = await job.runAnalysis(windowHours: hours, trigger: trigger)
            if trigger != "manual" { lastScheduledRun = Date() }
            let after = RunStore.latestRunSummary(dir: Paths.runsDir)?.id
            let wrote = after != nil && after != before
            refreshSummary(jobOK: o.ok && wrote)
        }
    }

    func refreshSummary(jobOK: Bool = true) {
        guard let s = RunStore.latestRunSummary(dir: Paths.runsDir) else {
            phase = jobOK ? .idle : .attention
            if !jobOK { attentionAcknowledged = false }   // fresh alert
            summary = jobOK ? "No runs yet" : "Last run failed"; return
        }
        let bad = !jobOK || s.status != "ok"
        phase = bad ? .attention : .idle
        if bad { attentionAcknowledged = false }          // a new attention result re-arms the triangle
        summary = "\(s.id.replacingOccurrences(of: "T", with: " ")) · \(Int(s.windowHours))h · "
            + (s.status == "ok" && jobOK ? "✅ All clear" : "⚠️ \(s.attentionCount) need attention")
    }
}
