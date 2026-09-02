import Foundation

/// Alert trip rule — mirrors the dashboard's `runStats` health definition (web/app.js) plus a
/// configurable absolute error-count trip. A record trips when it "needs attention" by the same
/// rule the dashboard uses (status ≠ ok, or Slow Stream rate ≥ slowStreamPerHour), OR when the
/// total error count reaches `errorCount`.
public struct AlertThreshold: Sendable, Equatable {
    public var errorCount: Int
    public var slowStreamPerHour: Double
    public init(errorCount: Int, slowStreamPerHour: Double = 10) {
        self.errorCount = errorCount
        self.slowStreamPerHour = slowStreamPerHour
    }
}

/// A push-ready alert, short enough for a phone notification.
public struct Alert: Sendable, Equatable {
    public var title: String
    public var body: String
    public init(title: String, body: String) { self.title = title; self.body = body }
}

public enum ThresholdEvaluator {
    static func errorTotal(_ record: [String: Any]) -> Int {
        // Warnings (retry-absorbed / no user impact) don't count; a missing severity is a
        // pre-severity historical record and counts as error.
        (record["errorCategories"] as? [[String: Any]] ?? [])
            .filter { ($0["severity"] as? String) != "warning" }
            .reduce(0) { $0 + (($1["count"] as? NSNumber)?.intValue ?? 0) }
    }

    /// An alert if this record trips the threshold, else nil.
    public static func evaluate(record: [String: Any], threshold: AlertThreshold) -> Alert? {
        let status = record["status"] as? String ?? "ok"
        let hours = ((record["window"] as? [String: Any])?["hours"] as? NSNumber)?.doubleValue ?? 1
        let latency = record["latency"] as? [String: Any]
        let slow = (latency?["slowStreamCount"] as? NSNumber)?.intValue ?? 0
        let slowHigh = Double(slow) / max(hours, 1) >= threshold.slowStreamPerHour
        let errTotal = errorTotal(record)
        // "needs attention" is the dashboard's eff-health rule; errorCount is the user's extra trip.
        guard status != "ok" || slowHigh || errTotal >= threshold.errorCount else { return nil }

        let stamp = (record["id"] as? String ?? "run").replacingOccurrences(of: "T", with: " ")
        let p95 = (latency?["p95s"] as? NSNumber)?.doubleValue
        let p95Str = p95.map { String(format: "%.0f", $0) } ?? "—"
        var line = "错误 \(errTotal)"
        if let requests = (record["traffic"] as? [String: Any])?["requests"] as? NSNumber {
            line += "/\(requests.intValue)"
        }
        line += " · p95 \(p95Str)s · slow \(slow)"
        let attention = (record["attentionItems"] as? [String])?.first
        return Alert(title: "InkPal Monitor ⚠️ 需关注",
                     body: attention.map { "\(stamp) · \(line)\n\($0)" } ?? "\(stamp) · \(line)")
    }

    /// The single most-severe alert (highest error total among tripping records) across raw record
    /// JSONs, or nil if none trip — collapses a catch-up batch into one push.
    public static func worstAlert(recordJSONs: [Data], threshold: AlertThreshold) -> Alert? {
        var best: (score: Int, alert: Alert)?
        for data in recordJSONs {
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let alert = evaluate(record: obj, threshold: threshold) else { continue }
            let score = errorTotal(obj)
            if best == nil || score > best!.score { best = (score, alert) }
        }
        return best?.alert
    }
}
