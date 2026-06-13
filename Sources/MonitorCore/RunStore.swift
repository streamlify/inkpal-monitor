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

    /// Parse just the fields the menu bar summary needs from the most-recent run file.
    public static func latestRunSummary(dir: URL) -> RunSummary? {
        guard let f = sortedJSONFiles(dir).last,
              let d = try? Data(contentsOf: f),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let window = obj["window"] as? [String: Any]
        return RunSummary(
            id: obj["id"] as? String ?? f.deletingPathExtension().lastPathComponent,
            status: obj["status"] as? String ?? "ok",
            windowHours: (window?["hours"] as? NSNumber)?.doubleValue ?? 24,
            attentionCount: (obj["attentionItems"] as? [Any])?.count ?? 0)
    }
}
