import Foundation

public enum Scheduler {
    public static let allowedMonitorIntervals = [1, 2, 4, 8]

    /// Start of the clock hour containing `date` (minute/second zeroed).
    public static func hourStart(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: calendar.component(.hour, from: date), minute: 0, second: 0, of: date)!
    }

    /// Automatic monitoring is quiet from 00:00 up to, but not including, 08:00 local time.
    public static func isNightQuietHours(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 0 && hour < 8
    }

    public static func normalizedMonitorInterval(_ hours: Int) -> Int {
        allowedMonitorIntervals.contains(hours) ? hours : Defaults.monitorIntervalHours
    }

    public static func dueMonitorHours(
        now: Date,
        lastScheduledEnd: Date?,
        lastFailedAttempt: Date? = nil,
        configuredIntervalHours: Int,
        calendar: Calendar = .current
    ) -> Int? {
        if isNightQuietHours(now, calendar: calendar) { return nil }
        if failedThisHour(lastFailedAttempt, now: now, calendar: calendar) { return nil }
        guard let lastScheduledEnd else { return 1 }
        let missed = missedHours(now: now, lastRun: lastScheduledEnd, calendar: calendar)
        guard missed > 0 else { return nil }
        guard missed >= normalizedMonitorInterval(configuredIntervalHours) else { return nil }
        return min(missed, 24)
    }

    /// The local day the daily summary written at `now` covers — yesterday — as its YYYY-MM-DD name
    /// and its [start, end) instants (23 or 25 hours long across a daylight-saving change).
    public static func dailySummaryWindow(now: Date, calendar: Calendar = .current) -> (day: String, start: Date, end: Date) {
        let end = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -1, to: end)!
        let c = calendar.dateComponents([.year, .month, .day], from: start)
        return (String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!), start, end)
    }

    /// Due once yesterday's hourly records are complete — the morning backfill has carried
    /// coverage past today's midnight — and its summary isn't written yet.
    public static func isDailySummaryDue(
        now: Date,
        coveredUntil: Date?,
        summaryExists: Bool,
        lastFailedAttempt: Date? = nil,
        calendar: Calendar = .current
    ) -> Bool {
        guard !isNightQuietHours(now, calendar: calendar), !summaryExists,
              !failedThisHour(lastFailedAttempt, now: now, calendar: calendar),
              let coveredUntil else { return false }
        return coveredUntil >= calendar.startOfDay(for: now)
    }

    /// A failed run leaves nothing on disk, so it stays owed on every tick. Ceiling: one retry per clock hour, no finer backoff.
    static func failedThisHour(_ lastFailedAttempt: Date?, now: Date, calendar: Calendar) -> Bool {
        guard let lastFailedAttempt else { return false }
        return hourStart(lastFailedAttempt, calendar: calendar) == hourStart(now, calendar: calendar)
    }

    /// Whole clock-hour boundaries crossed since `lastRun` — i.e. how many hourly slots are now owed.
    /// 0 when there's never been a run (the caller fires the first run) or we're still in the same hour.
    /// Counting boundaries (not elapsed seconds) is what catches a short-but-boundary-crossing sleep,
    /// e.g. 14:10 → 16:01 crosses 15:00 and 16:00 → 2, even though < 2h elapsed.
    public static func missedHours(now: Date, lastRun: Date?, calendar: Calendar = .current) -> Int {
        guard let last = lastRun else { return 0 }
        let h = Int(hourStart(now, calendar: calendar).timeIntervalSince(hourStart(last, calendar: calendar)) / 3600)
        return max(0, h)
    }
}
