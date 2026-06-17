import Foundation

public struct RunSummary: Equatable, Sendable {
    public var id: String
    public var status: String
    public var windowHours: Double
    public var attentionCount: Int
}

public enum RunStore {
    /// Returns *.json files in `dir` sorted ascending by filename (which is timestamp-based).
    static func sortedJSONFiles(_ dir: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Concatenate each valid *.json file's raw bytes into one JSON array (no re-encode).
    /// Files that are not valid JSON objects are silently skipped.
    public static func aggregatedJSON(dir: URL) -> Data {
        var parts: [Data] = []
        for f in sortedJSONFiles(dir) {
            guard let d = try? Data(contentsOf: f),
                  (try? JSONSerialization.jsonObject(with: d)) != nil else { continue }
            parts.append(d)
        }
        var out = Data("[".utf8)
        for (i, p) in parts.enumerated() { if i > 0 { out.append(Data(",".utf8)) }; out.append(p) }
        out.append(Data("]".utf8))
        return out
    }

    /// Summary for the menu bar = the run with the most-recent COVERAGE (max window.endUTC), not the
    /// lexicographically-last filename. Hourly ids are the analyzed hour's start (minute 00), so a
    /// same-hour manual run (minute > 00) or a legacy file could otherwise out-sort a fresh hourly write.
    public static func latestRunSummary(dir: URL) -> RunSummary? {
        var best: (key: String, obj: [String: Any], id: String)?
        for f in sortedJSONFiles(dir) {
            guard let d = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            let id = obj["id"] as? String ?? f.deletingPathExtension().lastPathComponent
            // ISO8601 UTC strings compare lexicographically; fall back to id when window is absent
            let key = ((obj["window"] as? [String: Any])?["endUTC"] as? String) ?? id
            if best == nil || key > best!.key { best = (key, obj, id) }
        }
        guard let b = best else { return nil }
        let window = b.obj["window"] as? [String: Any]
        return RunSummary(
            id: b.id,
            status: b.obj["status"] as? String ?? "ok",
            windowHours: (window?["hours"] as? NSNumber)?.doubleValue ?? 24,
            attentionCount: (b.obj["attentionItems"] as? [Any])?.count ?? 0)
    }

    /// True if any *.json record was written/modified at or after `since` AND parses as JSON — confirms a
    /// run actually produced a usable record (the dashboard skips unparseable files, so a fresh-but-corrupt
    /// write shouldn't read as success). Robust to whichever id the run chose.
    public static func hasFreshRecord(dir: URL, since: Date) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.contains { f in
            guard f.pathExtension == "json",
                  ((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= since,
                  let d = try? Data(contentsOf: f),
                  (try? JSONSerialization.jsonObject(with: d)) != nil else { return false }
            return true
        }
    }
}
