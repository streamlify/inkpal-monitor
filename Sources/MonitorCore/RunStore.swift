import Foundation

public struct RunSummary: Equatable, Sendable {
    public var id: String
    public var status: String
    public var windowHours: Double
    public var attentionCount: Int
}

public enum RunStore {
    private static func hasFutureWindow(
        _ obj: [String: Any],
        relativeTo now: Date,
        formatter: ISO8601DateFormatter
    ) -> Bool {
        guard let window = obj["window"] as? [String: Any],
              let endString = window["endUTC"] as? String,
              let end = formatter.date(from: endString) else { return false }
        return end > now
    }

    /// Returns *.json files in `dir` sorted ascending by filename (which is timestamp-based).
    static func sortedJSONFiles(_ dir: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Concatenate each valid *.json file's raw bytes into one JSON array (no re-encode).
    /// Files that are not valid JSON objects are silently skipped.
    public static func aggregatedJSON(dir: URL, now: Date = Date()) -> Data {
        var parts: [Data] = []
        let formatter = ISO8601DateFormatter()
        for f in sortedJSONFiles(dir) {
            guard let d = try? Data(contentsOf: f),
                  let parsed = try? JSONSerialization.jsonObject(with: d) else { continue }
            if let obj = parsed as? [String: Any],
               hasFutureWindow(obj, relativeTo: now, formatter: formatter) { continue }
            parts.append(d)
        }
        var out = Data("[".utf8)
        for (i, p) in parts.enumerated() { if i > 0 { out.append(Data(",".utf8)) }; out.append(p) }
        out.append(Data("]".utf8))
        return out
    }

    /// Projection of a RunRecord down to the fields the dashboard needs before a run is selected:
    /// the run-card row, the charts, and the legend/colour maps. Everything the detail panel alone
    /// reads (per-category prose, p50, slowestLane, attentionItems text, comparisonNote, traffic,
    /// revision) stays behind in the full record and is fetched per-id on demand.
    ///
    /// Shape is a strict subset of the full record — same keys, same nesting — so the dashboard runs
    /// the same code over either, and a failed detail fetch degrades instead of breaking. The lone
    /// exception is `attnCount`, which replaces the `attentionItems` array the cards only count.
    ///
    /// Allow-list, not deny-list: a field added to RunRecord later stays out of the index (and out of
    /// the first paint) until it is named here.
    public static func indexRecord(from json: Data) -> Data? {
        guard let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let id = obj["id"] as? String else { return nil }
        var out: [String: Any] = ["id": id]
        for k in ["status", "trigger", "startedAt", "window"] where obj[k] != nil { out[k] = obj[k] }
        if let cats = obj["errorCategories"] as? [[String: Any]] {
            out["errorCategories"] = cats.map { c in
                c.filter { ["key", "name", "count", "severity"].contains($0.key) }
            }
        }
        if let lat = obj["latency"] as? [String: Any] {
            var out2 = lat.filter { ["p95s", "p99s", "slowStreamCount"].contains($0.key) }
            if let lanes = lat["slowLanes"] as? [[String: Any]] {
                // every lane is kept, zero-count included: modelSeries() assigns colours by first
                // appearance without looking at count, so dropping one would reshuffle the palette
                out2["slowLanes"] = lanes.map { l in
                    l.filter { ["model", "provider", "count"].contains($0.key) }
                }
            }
            out["latency"] = out2
        }
        let attn = (obj["attentionItems"] as? [Any])?.count ?? 0
        if attn > 0 { out["attnCount"] = attn }
        return try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
    }

    /// Cheap identity for what `indexJSON` would produce: file count + newest mtime, plus the clock
    /// hour, because the future-window cut moves with it. A directory scan, not 2000 file reads.
    public static func indexStamp(dir: URL, now: Date = Date()) -> String {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var count = 0
        var newest = Date.distantPast
        for f in files where f.pathExtension == "json" {
            count += 1
            let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if m > newest { newest = m }
        }
        return "\(count)-\(newest.timeIntervalSince1970)-\(Int(now.timeIntervalSince1970) / 3600)"
    }

    /// The local mirror of the cloud's /index: every record on disk projected to first-paint fields.
    /// Lets the tool's own page skip the cross-region round trip to RTDB entirely.
    ///
    /// Parsing and re-encoding every record costs ~280ms at 2000 files, which is the whole page load
    /// on loopback — callers serve it through a cache keyed on `indexStamp`.
    public static func indexJSON(dir: URL, now: Date = Date()) -> Data {
        var parts: [Data] = []
        let formatter = ISO8601DateFormatter()
        for f in sortedJSONFiles(dir) {
            guard let d = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            if hasFutureWindow(obj, relativeTo: now, formatter: formatter) { continue }
            guard let projected = indexRecord(from: d) else { continue }
            parts.append(projected)
        }
        var out = Data("[".utf8)
        for (i, p) in parts.enumerated() { if i > 0 { out.append(Data(",".utf8)) }; out.append(p) }
        out.append(Data("]".utf8))
        return out
    }

    /// One record's raw bytes by id, for the detail fetch that follows `indexJSON`. `id` is used as a
    /// filename, so anything that is not an id-shaped string is refused rather than sanitised.
    public static func record(dir: URL, id: String) -> Data? {
        guard !id.isEmpty, id.count <= 64,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        return try? Data(contentsOf: dir.appendingPathComponent(id + ".json"))
    }

    /// Summary for the menu bar = the run with the most-recent COVERAGE (max window.endUTC), not the
    /// lexicographically-last filename. Hourly ids are the analyzed hour's start (minute 00), so a
    /// same-hour manual run (minute > 00) or a legacy file could otherwise out-sort a fresh hourly write.
    public static func latestRunSummary(dir: URL, now: Date = Date()) -> RunSummary? {
        var best: (key: String, obj: [String: Any], id: String)?
        let formatter = ISO8601DateFormatter()
        for f in sortedJSONFiles(dir) {
            guard let d = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            guard !hasFutureWindow(obj, relativeTo: now, formatter: formatter) else { continue }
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

    /// Watermark for automatic hourly coverage: the point up to which scheduled/catchup records
    /// cover the clock hours with no fillable gap. Normally the max window.endUTC among hourly
    /// auto records; when hours are missing within the trailing 24h of that maximum (a partially
    /// successful batch — e.g. 8 owed, only the last one written), returns the START of the oldest
    /// such gap so the next tick re-owes and re-covers the missing hours. Gaps older than 24h
    /// (beyond the catchup cap) or before the earliest record (pre-install history) are not
    /// fillable and are ignored. Derived from the records on disk (not a separate watermark
    /// state), so a missed/failed run self-heals on the next tick. Manual runs are ignored.
    /// nil = no scheduled hourly record yet.
    public static func scheduledCoverageWatermark(dir: URL, now: Date = Date()) -> Date? {
        let fmt = ISO8601DateFormatter()
        var ends: Set<Date> = []
        for f in sortedJSONFiles(dir) {
            guard let d = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            let trigger = obj["trigger"] as? String ?? ""
            guard trigger == "scheduled" || trigger == "catchup" else { continue }
            let window = obj["window"] as? [String: Any]
            let hours = (window?["hours"] as? NSNumber)?.doubleValue ?? 24
            guard hours <= 1,
                  let endStr = window?["endUTC"] as? String,
                  let end = fmt.date(from: endStr),
                  end <= now else { continue }
            ends.insert(end)
        }
        guard let latest = ends.max(), let earliest = ends.min() else { return nil }
        var oldestGapEnd: Date?
        // k ≤ 23, not 24: a gap ENDING at latest-24h needs coverage STARTING at latest-25h, which a
        // 24h-capped catch-up anchored at "now" can never reach — flagging it would loop forever.
        for k in 1...23 {
            let candidate = latest.addingTimeInterval(TimeInterval(-3600 * k))
            if candidate < earliest { break }   // pre-history: before monitoring began
            if !ends.contains(candidate) { oldestGapEnd = candidate }
        }
        // A gap hour ENDING at oldestGapEnd means coverage stops at that hour's start.
        return oldestGapEnd.map { $0.addingTimeInterval(-3600) } ?? latest
    }

    /// Acceptance check for an automatic batch that owed N specific clock hours: true only when
    /// EVERY expected hour window has a fresh (mtime ≥ since), parseable, hourly record on disk.
    /// hasFreshRecord's "at least one" is not enough for batches — a run that wrote only its last
    /// hour would otherwise read as success while the earlier hours are silently lost (and the
    /// max-endUTC watermark would advance past them forever).
    public static func hasCompleteRun(dir: URL, expectedHourEnds: [Date], since: Date) -> Bool {
        guard !expectedHourEnds.isEmpty else { return false }
        let fmt = ISO8601DateFormatter()
        var fresh: Set<Date> = []
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for f in files where f.pathExtension == "json" {
            guard ((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= since,
                  let d = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let window = obj["window"] as? [String: Any],
                  ((window["hours"] as? NSNumber)?.doubleValue ?? 24) <= 1,
                  let endStr = window["endUTC"] as? String, let end = fmt.date(from: endStr) else { continue }
            fresh.insert(end)
        }
        return expectedHourEnds.allSatisfy(fresh.contains)
    }

    /// Raw bytes of every parseable *.json record modified at/after `since` — the records a run just
    /// wrote, for publishing to the remote store. Same freshness+parseable filter as hasFreshRecord.
    public static func recordsModified(dir: URL, since: Date) -> [Data] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { f -> Data? in
            guard f.pathExtension == "json",
                  ((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= since,
                  let d = try? Data(contentsOf: f),
                  (try? JSONSerialization.jsonObject(with: d)) != nil else { return nil }
            return d
        }
    }

    /// The daily summary an LLM wrote to `<dir>/<day>.json`, accepted only when it was modified at or
    /// after `since`, names that day and carries a non-blank headline (the push body). Anything else
    /// reads as not written, so the job is owed again.
    public static func dailySummary(dir: URL, day: String, since: Date = .distantPast) -> (json: Data, headline: String)? {
        let f = dir.appendingPathComponent("\(day).json")
        guard ((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= since,
              let d = try? Data(contentsOf: f),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              obj["date"] as? String == day,
              let headline = (obj["headline"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !headline.isEmpty else { return nil }
        return (d, headline)
    }

    /// True if any *.json record was written/modified at or after `since` AND parses as JSON — confirms a
    /// run actually produced a usable record (the dashboard skips unparseable files, so a fresh-but-corrupt
    /// write shouldn't read as success). Robust to whichever id the run chose. Used for MANUAL runs,
    /// whose window is not hour-aligned; automatic batches use hasCompleteRun.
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
