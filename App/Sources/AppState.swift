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
    @ObservationIgnored @AppStorage("analysisTool") private var analysisToolRaw = Defaults.analysisTool.rawValue
    var analysisTool: AnalysisTool {
        get { AnalysisTool(rawValue: analysisToolRaw) ?? Defaults.analysisTool }
        set { analysisToolRaw = newValue.rawValue }
    }
    @ObservationIgnored @AppStorage("monitorIntervalHours") private var monitorIntervalHoursRaw = Defaults.monitorIntervalHours
    var monitorIntervalHours: Int {
        get { Scheduler.allowedMonitorIntervals.contains(monitorIntervalHoursRaw) ? monitorIntervalHoursRaw : Defaults.monitorIntervalHours }
        set { monitorIntervalHoursRaw = Scheduler.allowedMonitorIntervals.contains(newValue) ? newValue : Defaults.monitorIntervalHours }
    }

    // Cloud sync + push — shared UserDefaults keys with SettingsView; empty config → sync no-ops.
    @ObservationIgnored @AppStorage("cloudSyncEnabled") private var cloudSyncEnabled = false
    @ObservationIgnored @AppStorage("databaseURL") private var databaseURL = Defaults.databaseURL
    @ObservationIgnored @AppStorage("firebaseProjectId") private var firebaseProjectId = Defaults.firebaseProjectId
    @ObservationIgnored @AppStorage("serviceAccountEmail") private var serviceAccountEmail = Defaults.serviceAccountEmail
    @ObservationIgnored @AppStorage("dashboardURL") var dashboardURL = Defaults.dashboardURL
    @ObservationIgnored @AppStorage("errorThreshold") private var errorThreshold = Defaults.errorThreshold

    @ObservationIgnored private let gate = JobGate()
    @ObservationIgnored private var server: APIServer?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastFailedAutoAttempt: Date?
    @ObservationIgnored private var lastFailedDailyAttempt: Date?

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
        let tool = analysisTool
        let executable = tool == .codex ? "codex" : "claude"
        if !(await runner.run(executable, ["--version"], stdin: nil, cwd: nil, timeout: 20)).ok {
            phase = .attention; summary = "\(tool.displayName) CLI unavailable — check install & login"
        } else if !(await runner.run("gcloud", ["auth", "print-access-token", "--account=\(Defaults.gcloudAccount)"], stdin: nil, cwd: nil, timeout: 30)).ok {
            phase = .attention; summary = "gcloud not authenticated as \(Defaults.gcloudAccount) — run gcloud auth login"
        }
    }

    func tick() { runDueIfNeeded() }
    // wake/launch also just re-checks what's due (catch-up vs a single hourly run)
    func checkCatchUp() { runDueIfNeeded() }
    // Single decision point (per-minute timer + wake handler both route here). The owed span is derived
    // from the records on disk — the end of the last scheduled/catchup hourly coverage to now — so missed
    // OR failed runs self-heal: the next tick still sees the gap and re-covers every missing clock hour.
    // The configured interval controls when automatic monitoring is due; night hours are held until 08:00;
    // a failed automatic run is retried once per clock hour. With no hourly run due, the daily summary may be.
    private func runDueIfNeeded() {
        let lastEnd = RunStore.scheduledCoverageWatermark(dir: Paths.runsDir)
        guard let hours = Scheduler.dueMonitorHours(
            now: Date(),
            lastScheduledEnd: lastEnd,
            lastFailedAttempt: lastFailedAutoAttempt,
            configuredIntervalHours: monitorIntervalHours
        ) else { return runDailyIfDue(coveredUntil: lastEnd) }
        run(hours: hours, trigger: lastEnd != nil && hours > monitorIntervalHours ? "catchup" : "scheduled")
    }
    func runNow() { run(hours: 1, trigger: "manual") }
    // The hourly script alone, no LLM: brings coverage up to the last complete hour (or re-fetches it).
    // Written as scheduled/catchup, not manual, so the records count as hourly coverage.
    func fetchNow() {
        let owed = Scheduler.missedHours(now: Date(), lastRun: RunStore.scheduledCoverageWatermark(dir: Paths.runsDir))
        let hours = min(max(owed, 1), 24)
        run(hours: hours, trigger: hours > 1 ? "catchup" : "scheduled", fetchOnly: true)
    }
    // open a visible Terminal running the analysis live (decoupled from the headless gate; skill writes the RunRecord)
    func analyzeInTerminal() { TerminalLauncher.analyze(hours: 1, repoPath: serverRepoPath, tool: analysisTool) }
    var localDashboardURL: URL? { serverPort.map { URL(string: "http://127.0.0.1:\($0)/")! } }
    func openDashboard() { if let u = localDashboardURL { NSWorkspace.shared.open(u) } }
    var cloudDashboardURL: URL? { dashboardURL.isEmpty ? nil : URL(string: dashboardURL) }
    func openCloudDashboard() { if let u = cloudDashboardURL { NSWorkspace.shared.open(u) } }

    private func run(hours: Int, trigger: String, fetchOnly: Bool = false) {
        let byUser = trigger == "manual" || fetchOnly
        guard phase != .running else {
            if byUser { summary = "Busy — please wait…" }
            return
        }
        Task {
            guard await gate.tryAcquire() else { if byUser { summary = "Busy — please wait…" }; return }
            defer { Task { await gate.release() } }
            let started = Date()
            phase = .running
            let tool = analysisTool
            summary = fetchOnly ? "Fetching logs… (\(hours)h)"
                : trigger == "catchup" ? "Catching up with \(tool.displayName)… (\(hours)h)" : "Analyzing with \(tool.displayName)… (\(hours)h window)"
            let job = makeJob(tool)
            // Freeze the span anchor BEFORE the run: the prompt embeds the exact --start/--end derived
            // from it, and acceptance below checks the SAME hours — a run straddling an hour boundary
            // can't be judged against a shifted span.
            let o = fetchOnly
                ? await job.fetchLogs(windowHours: hours, trigger: trigger, anchor: started)
                : await job.runAnalysis(windowHours: hours, trigger: trigger, anchor: started)
            // Acceptance: an automatic batch owes `hours` specific clock-hour records — require ALL of
            // them fresh on disk, so a partial batch reads as failure and the gap-aware watermark re-owes
            // the missing hours on the next tick. Manual runs keep the any-fresh-record check (their
            // window is not hour-aligned). No watermark to advance — it's recomputed from the records.
            let wrote: Bool
            if trigger == "manual" {
                wrote = RunStore.hasFreshRecord(dir: Paths.runsDir, since: started)
            } else {
                let anchorEnd = Scheduler.hourStart(started)
                let expected = (0..<hours).map { anchorEnd.addingTimeInterval(TimeInterval(-3600 * $0)) }
                wrote = RunStore.hasCompleteRun(dir: Paths.runsDir, expectedHourEnds: expected, since: started)
                if !wrote { lastFailedAutoAttempt = started }
            }
            refreshSummary(jobOK: o.ok && wrote)
            if wrote { await publishToCloud(since: started) }
        }
    }

    /// Publish the records this run wrote to Firebase RTDB and push a threshold alert if any trips.
    /// Best-effort and gated on Settings being configured — never affects the local analysis flow.
    private func publishToCloud(since: Date) async {
        guard let publisher = cloudPublisher else { return }
        let records = RunStore.recordsModified(dir: Paths.runsDir, since: since)
        await publisher.sync(recordJSONs: records, threshold: AlertThreshold(errorCount: errorThreshold))
    }

    private var cloudPublisher: RemotePublisher? {
        let config = RemotePublisher.Config(
            databaseURL: databaseURL, projectId: firebaseProjectId,
            serviceAccountEmail: serviceAccountEmail, dashboardURL: dashboardURL)
        guard cloudSyncEnabled, config.isConfigured else { return nil }
        return RemotePublisher(config: config, runner: ProcessCommandRunner(extraEnv: ProcessCommandRunner.gcloudEnv, registry: .shared))
    }

    /// Yesterday's summary, once the morning backfill has completed yesterday's hourly records.
    /// Shares the gate with hourly runs, which take priority; a failure is retried once per clock hour.
    private func runDailyIfDue(coveredUntil: Date?) {
        let now = Date()
        let (day, start, end) = Scheduler.dailySummaryWindow(now: now)
        guard phase != .running, Scheduler.isDailySummaryDue(
            now: now, coveredUntil: coveredUntil,
            summaryExists: RunStore.dailySummary(dir: Paths.dailyDir, day: day) != nil,
            lastFailedAttempt: lastFailedDailyAttempt) else { return }
        Task {
            guard await gate.tryAcquire() else { return }
            defer { Task { await gate.release() } }
            let started = Date()
            // The menu keeps reporting the hourly state (a failed hourly run must stay visible).
            let dailyFailedNote = " · daily summary failed"
            let (hourlyPhase, hourlySummary) = (phase, summary.replacingOccurrences(of: dailyFailedNote, with: ""))
            phase = .running
            let tool = analysisTool
            summary = "Writing the \(day) daily summary with \(tool.displayName)…"
            _ = await makeJob(tool).runDailySummary(day: day, start: start, end: end)
            let written = RunStore.dailySummary(dir: Paths.dailyDir, day: day, since: started)
            (phase, summary) = (hourlyPhase, hourlySummary)
            guard let written else {
                lastFailedDailyAttempt = started
                summary += dailyFailedNote
                return
            }
            await cloudPublisher?.publishDaily(day: day, json: written.json, headline: written.headline)
        }
    }

    private func makeJob(_ tool: AnalysisTool) -> AnalysisJob {
        AnalysisJob(runner: ProcessCommandRunner(extraEnv: ProcessCommandRunner.gcloudEnv, registry: .shared),
                    serverRepoPath: serverRepoPath, tool: tool)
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
