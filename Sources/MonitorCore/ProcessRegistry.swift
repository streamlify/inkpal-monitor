import Foundation

/// Tracks live child PIDs spawned by ProcessCommandRunner so the app can
/// terminate them (and their descendants) on quit — Foundation Process does
/// NOT kill children when the parent exits, so claude/node/gcloud would orphan.
public final class ProcessRegistry: @unchecked Sendable {
    public static let shared = ProcessRegistry()
    private let lock = NSLock()
    private var pids = Set<Int32>()
    public init() {}
    public func register(_ pid: Int32) { lock.lock(); pids.insert(pid); lock.unlock() }
    public func unregister(_ pid: Int32) { lock.lock(); pids.remove(pid); lock.unlock() }
    public var livePIDs: [Int32] { lock.lock(); defer { lock.unlock() }; return Array(pids) }

    /// SIGTERM every live child plus all of its descendants. Synchronous; safe to call at app quit.
    public func terminateAll() {
        let roots = livePIDs
        guard !roots.isEmpty else { return }
        let childMap = Self.childMap()
        var toKill = Set<Int32>()
        for r in roots { Self.collect(r, childMap, &toKill) }
        for pid in toKill { kill(pid, SIGTERM) }
    }
    static func collect(_ pid: Int32, _ map: [Int32: [Int32]], _ acc: inout Set<Int32>) {
        guard !acc.contains(pid) else { return }
        acc.insert(pid)
        for c in map[pid] ?? [] { collect(c, map, &acc) }
    }
    /// Build ppid → [child pid] from `ps`.
    static func childMap() -> [Int32: [Int32]] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "pid=,ppid="]
        let pipe = Pipe(); p.standardOutput = pipe
        guard (try? p.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var map: [Int32: [Int32]] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            if f.count >= 2, let pid = Int32(f[0]), let ppid = Int32(f[1]) {
                map[ppid, default: []].append(pid)
            }
        }
        return map
    }
}
