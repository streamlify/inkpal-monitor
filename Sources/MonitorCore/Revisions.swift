import Foundation

public struct Revision: Equatable, Sendable {
    public var name: String
    public var deployedAt: Date?
    public init(name: String, deployedAt: Date?) { self.name = name; self.deployedAt = deployedAt }
}

public enum Revisions {
    public static func fetch(runner: any CommandRunning, limit: Int,
                             region: String = Defaults.gcloudRegion, service: String = Defaults.gcloudService,
                             project: String = Defaults.gcloudProject) async -> [Revision] {
        let r = await runner.run("gcloud",
            ["run", "revisions", "list", "--service", service, "--region", region,
             "--project", project, "--limit", "\(limit)", "--format", "json"],
            stdin: nil, cwd: nil, timeout: 30)
        guard r.ok, let data = r.stdout.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let revs = arr.compactMap { item -> Revision? in
            guard let meta = item["metadata"] as? [String: Any], let name = meta["name"] as? String else { return nil }
            let ts = (meta["creationTimestamp"] as? String).flatMap(parseTimestamp)
            return Revision(name: name, deployedAt: ts)
        }
        // newest first — gcloud list order is not guaranteed, so sort by deploy time
        return revs.sorted { ($0.deployedAt ?? .distantPast) > ($1.deployedAt ?? .distantPast) }
    }

    // Cloud Run creationTimestamp is usually whole-second RFC3339, but tolerate fractional seconds too —
    // the default ISO8601DateFormatter returns nil on fractional input, which would silently misalign the schedule.
    static func parseTimestamp(_ s: String) -> Date? {
        let frac = ISO8601DateFormatter(); frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return frac.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}
