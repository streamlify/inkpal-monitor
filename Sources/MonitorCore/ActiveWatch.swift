import Foundation

public struct ActiveWatch: Codable, Equatable, Sendable {
    public var revision: String
    public var deployedAt: Date
    public var startedAt: Date
    public var offsetsMinutes: [Int]
    public var firedOffsets: [Int]
    public init(revision: String, deployedAt: Date, startedAt: Date, offsetsMinutes: [Int], firedOffsets: [Int]) {
        self.revision = revision; self.deployedAt = deployedAt; self.startedAt = startedAt
        self.offsetsMinutes = offsetsMinutes; self.firedOffsets = firedOffsets
    }
    // local formatter built on use — a shared static DateFormatter isn't Sendable under Swift 6
    static func stamp(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HHmm"; f.timeZone = .current
        return f.string(from: d)
    }
    public var shortRev: String { revision.replacingOccurrences(of: "inkpal-oct20-", with: "") }
    public var id: String { "\(Self.stamp(startedAt))-\(shortRev)" }
    public var scheduleLabels: [String] { offsetsMinutes.map(offsetLabel) }
    public func isFinalOffset(_ m: Int) -> Bool { m == offsetsMinutes.max() }
    public var sessionFileName: String { "\(id).json" }
    public var isComplete: Bool { Scheduler.allFired(offsetsMinutes: offsetsMinutes, fired: Set(firedOffsets)) }
    public func offsetLabel(_ m: Int) -> String { m % 60 == 0 ? "+\(m / 60)h" : "+\(m)m" }

    // persistence of the set of active sessions (multiple deploys can be watched concurrently)
    static var stateFile: URL { Paths.dataDir.appendingPathComponent("active-watches.json") }
    public static func loadAll() -> [ActiveWatch] {
        (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode([ActiveWatch].self, from: $0) } ?? []
    }
    public static func saveAll(_ watches: [ActiveWatch]) {
        if watches.isEmpty { try? FileManager.default.removeItem(at: stateFile); return }
        try? JSONEncoder().encode(watches).write(to: stateFile)
    }
}
