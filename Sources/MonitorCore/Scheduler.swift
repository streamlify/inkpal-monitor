import Foundation

public enum Scheduler {
    /// Start of the clock hour containing `date` (minute/second zeroed).
    public static func hourStart(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: calendar.component(.hour, from: date), minute: 0, second: 0, of: date)!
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
