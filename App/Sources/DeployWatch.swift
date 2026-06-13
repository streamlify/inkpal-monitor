import Foundation
import MonitorCore

/// Manages ZERO OR MORE concurrent deploy watches. One shared 30s timer fires the single most-overdue
/// checkpoint across all active watches (JobGate serializes the actual claude runs). Each watch is an
/// independent ActiveWatch with its own checkpoint schedule and its own watch-sessions/<id>.json file.
@MainActor
final class DeployWatch {
    enum Status {
        case running(String)    // a checkpoint is in flight
        case idle(String)       // watches active, none running
        case attention(String)  // last checkpoint failed
        case cleared            // no active watches left → caller reverts the menu bar to the analysis summary
    }
    private var watches: [ActiveWatch] = []
    private var running: String?   // id of the watch whose checkpoint is currently executing (holds the gate)
    private var lastAttempt: [String: Date] = [:]   // watch id → last checkpoint attempt, for fair scheduling
    private var timer: Timer?
    private let gate: JobGate
    private let serverRepoPath: String
    private let onStatus: (Status) -> Void
    init(gate: JobGate, serverRepoPath: String, onStatus: @escaping (Status) -> Void) {
        self.gate = gate; self.serverRepoPath = serverRepoPath; self.onStatus = onStatus
        // resume every unfinished session on launch, reconciling each against what Claude already wrote
        let raw = ActiveWatch.loadAll()
        guard !raw.isEmpty else { return }
        watches = raw.map(Self.reconcile).filter { !$0.isComplete }
        persist()   // also cleans active-watches.json if every persisted watch was already complete
        if !watches.isEmpty { startTimer(); Task { await tick() } }
    }
    var active: [ActiveWatch] { watches }

    /// Begin watching another deployment. Does NOT stop existing watches — they run concurrently.
    func start(revision: String, deployedAt: Date, offsets: [Int] = Defaults.checkpointOffsetsMinutes) {
        let w = ActiveWatch(revision: revision, deployedAt: deployedAt, startedAt: Date(),
                            offsetsMinutes: offsets, firedOffsets: [])
        watches.removeAll { $0.id == w.id }   // same-minute + same-revision restart → replace (ids would collide)
        watches.append(w)
        persist(); startTimer()
        Task { await tick() }
    }

    /// Cancel one watch. Stops its future checkpoints and, if its checkpoint is in flight, kills that claude run.
    func cancel(id: String) {
        let wasRunning = running == id
        watches.removeAll { $0.id == id }
        lastAttempt[id] = nil
        persist()
        // The gate guarantees the in-flight checkpoint is the ONLY gated claude run, so terminateAll targets it.
        // (The cancelled watch's result is then discarded by the firstIndex guard in tick.)
        if wasRunning { ProcessRegistry.shared.terminateAll() }
        if watches.isEmpty { stopTimer() }
        // Only touch the menu-bar phase when no OTHER watch's checkpoint is still in flight — cancelling an idle
        // watch while a different one is mid-run must not flip the .running display to idle.
        if running == nil || wasRunning { onStatus(watches.isEmpty ? .cleared : .idle(idleSummary())) }
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
    }
    private func stopTimer() { timer?.invalidate(); timer = nil }
    private func persist() { ActiveWatch.saveAll(watches) }
    private func idleSummary() -> String {
        guard let w = watches.first else { return "" }
        return watches.count == 1
            ? "Deploy watch \(w.shortRev) · \(w.firedOffsets.count)/\(w.offsetsMinutes.count)"
            : "\(watches.count) deploy watches active"
    }

    /// The next checkpoint to fire across all watches. Picks the LEAST-RECENTLY-ATTEMPTED watch first (never-attempted
    /// wins), tie-broken by most-overdue. This keeps a watch whose checkpoint keeps FAILING (success-gated → stays due)
    /// from monopolizing the timer and starving the other watches. nil if nothing is due.
    private func nextDue() -> (watch: ActiveWatch, offset: Int)? {
        let now = Date()
        var candidates: [(watch: ActiveWatch, offset: Int, scheduled: Date)] = []
        for w in watches {
            let due = Scheduler.dueCheckpoints(deployedAt: w.deployedAt, now: now,
                                               offsetsMinutes: w.offsetsMinutes, fired: Set(w.firedOffsets))
            guard let off = due.first else { continue }
            candidates.append((w, off, w.deployedAt.addingTimeInterval(Double(off) * 60)))
        }
        return candidates.min { a, b in
            let la = lastAttempt[a.watch.id] ?? .distantPast, lb = lastAttempt[b.watch.id] ?? .distantPast
            return la != lb ? la < lb : a.scheduled < b.scheduled
        }.map { ($0.watch, $0.offset) }
    }

    private func tick() async {
        guard !watches.isEmpty else { stopTimer(); return }
        guard running == nil else { return }                 // one checkpoint at a time
        guard let (w, next) = nextDue() else { onStatus(.idle(idleSummary())); return }
        guard await gate.tryAcquire() else { return }        // a daily analysis holds the gate → retry next tick
        defer { running = nil; Task { await gate.release() } }
        guard watches.contains(where: { $0 == w }) else { return }   // cancelled while waiting for the gate
        running = w.id
        lastAttempt[w.id] = Date()   // record the attempt now (even if it fails) so nextDue rotates to other watches
        let label = w.offsetLabel(next)
        onStatus(.running("Deploy watch \(w.shortRev) \(label)…"))
        let file = Paths.watchDir.appendingPathComponent(w.sessionFileName).path
        // isFirst = no resumable session yet → skill builds the skeleton. A valid skeleton (crash/retry) → append.
        // A half-written/corrupt file is NOT resumable, so it gets rebuilt rather than endlessly failing to append.
        let isFirst = !Self.isResumableSession(file)
        let job = ClaudeJob(runner: ProcessCommandRunner(extraEnv: ProcessCommandRunner.gcloudEnv, registry: .shared),
                            serverRepoPath: serverRepoPath)
        let o = await job.runDeployWatch(revision: w.revision, deployedAt: w.deployedAt, offsetLabel: label,
                                         isFirst: isFirst, isFinal: w.isFinalOffset(next),
                                         scheduleLabels: w.scheduleLabels, sessionFile: file)
        // the watch may have been cancelled while claude ran (minutes-long) — discard the stale result.
        // match by value (startedAt is sub-second): the minute-precision id can collide on a same-minute restart.
        guard let i = watches.firstIndex(where: { $0 == w }) else { return }
        // mark fired ONLY if the checkpoint succeeded AND the session file got the offset — else leave due, retry
        let wrote = o.ok && Self.sessionHasOffset(file, label)
        guard wrote else { onStatus(.attention("Deploy watch \(label) failed — retrying next tick")); return }
        watches[i].firedOffsets.append(next)
        if watches[i].isComplete {
            let done = watches.remove(at: i); lastAttempt[done.id] = nil; persist()
            if watches.isEmpty { stopTimer(); onStatus(.cleared) }
            else { onStatus(.idle("Deploy watch \(done.shortRev) complete · \(watches.count) active")) }
        } else {
            persist(); onStatus(.idle("Deploy watch \(w.shortRev) · \(label) done"))
        }
    }

    /// Crash-safety: if we crashed after Claude wrote a checkpoint but before recording it, the session file is
    /// ahead of firedOffsets. Merge the landed offsets back so we don't re-fire (and don't rebuild the skeleton).
    static func reconcile(_ w0: ActiveWatch) -> ActiveWatch {
        var w = w0
        let landed = sessionOffsets(Paths.watchDir.appendingPathComponent(w.sessionFileName).path)
        guard !landed.isEmpty else { return w }
        w.firedOffsets = Set(w.firedOffsets).union(w.offsetsMinutes.filter { landed.contains(w.offsetLabel($0)) }).sorted()
        return w
    }
    static func sessionOffsets(_ path: String) -> Set<String> {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let cps = obj["checkpoints"] as? [[String: Any]] else { return [] }
        return Set(cps.compactMap { $0["offset"] as? String })
    }
    /// A session we can resume into: parses as an object carrying a `checkpoints` array (skeleton or further).
    /// Missing or half-written/corrupt files are not resumable → caller treats the checkpoint as the first one.
    static func isResumableSession(_ path: String) -> Bool {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        return obj["checkpoints"] is [Any]
    }
    static func sessionHasOffset(_ path: String, _ offsetLabel: String) -> Bool {
        sessionOffsets(path).contains(offsetLabel)
    }
}
