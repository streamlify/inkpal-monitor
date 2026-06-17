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

    @ObservationIgnored @AppStorage("serverRepoPath") var serverRepoPath = Defaults.serverRepoPath

    @ObservationIgnored private let gate = JobGate()
    @ObservationIgnored private var server: APIServer?
    @ObservationIgnored private var timer: Timer?
    // last scheduled/catchup run time — drives the hourly cadence and catch-up span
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
        // tick every minute; fires the hourly analysis once per clock hour (top of hour)
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkCatchUp() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            ProcessRegistry.shared.terminateAll()
        }
        Task { await preflight(); if phase == .idle { refreshSummary(); checkCatchUp() } }
    }

    private func startServer() {
        let webRoot = Self.resolveWebRoot()
        let s = APIServer(webRoot: webRoot, runsDir: Paths.runsDir)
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

    func tick() { runDueIfNeeded() }
    // wake/launch also just re-checks what's due (catch-up vs a single hourly run)
    func checkCatchUp() { runDueIfNeeded() }
    // single decision point so the per-minute timer and the wake handler can't double-fire or lose a catch-up:
    // ≥2 missed clock hours → one batched catch-up; exactly 1 (or never-run) → a normal hourly run.
    private func runDueIfNeeded() {
        let missed = Scheduler.missedHours(now: Date(), lastRun: lastScheduledRun)
        if missed >= 2 { run(hours: min(missed, 24), trigger: "catchup") }
        else if missed >= 1 || lastScheduledRun == nil { run(hours: 1, trigger: "scheduled") }
    }
    func runNow() { run(hours: 1, trigger: "manual") }
    // open a visible Terminal running the analysis live (decoupled from the headless gate; skill writes the RunRecord)
    func analyzeInTerminal() { TerminalLauncher.analyze(hours: 1, repoPath: serverRepoPath) }
    var dashboardURL: URL? { serverPort.map { URL(string: "http://127.0.0.1:\($0)/")! } }
    func openDashboard() { if let u = dashboardURL { NSWorkspace.shared.open(u) } }

    private func run(hours: Int, trigger: String) {
        guard phase != .running else {
            if trigger == "manual" { summary = "Busy — please wait…" }
            return
        }
        Task {
            guard await gate.tryAcquire() else { if trigger == "manual" { summary = "Busy — please wait…" }; return }
            defer { Task { await gate.release() } }
            // watermark = the current hour's start at DISPATCH, so a run that finishes after a new hour
            // boundary doesn't mark that next (unanalyzed) hour as covered. [oldWatermark, coverTo) ==
            // exactly the completed clock hours this run analyzes.
            let coverTo = Scheduler.hourStart(Date())
            let started = Date()
            phase = .running
            summary = trigger == "catchup" ? "Catching up… (\(hours)h)" : "Analyzing… (\(hours)h window)"
            let job = ClaudeJob(runner: ProcessCommandRunner(extraEnv: ProcessCommandRunner.gcloudEnv, registry: .shared), serverRepoPath: serverRepoPath)
            let o = await job.runAnalysis(windowHours: hours, trigger: trigger)
            if trigger != "manual" { lastScheduledRun = coverTo }
            // success = claude ok AND a RunRecord was actually written this run (by mtime, not filename order)
            let wrote = RunStore.hasFreshRecord(dir: Paths.runsDir, since: started)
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
