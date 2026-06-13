import Foundation

public enum Scheduler {
    public static let catchUpSlack: TimeInterval = 24.5 * 3600

    public static func nextFire(after now: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date {
        let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today)!
    }

    public static func shouldCatchUp(lastScheduledRun: Date?, now: Date) -> Bool {
        guard let last = lastScheduledRun else { return true }
        return now.timeIntervalSince(last) > catchUpSlack
    }

    public static func isDue(now: Date, hour: Int, minute: Int, lastScheduledRun: Date?, calendar: Calendar = .current) -> Bool {
        let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
        guard now >= today else { return false }
        guard let last = lastScheduledRun else { return true }
        return last < today
    }

    /// Returns checkpoint offsets (minutes) whose deployedAt+offset <= now and not yet fired, ascending.
    public static func dueCheckpoints(deployedAt: Date, now: Date, offsetsMinutes: [Int], fired: Set<Int>) -> [Int] {
        offsetsMinutes.filter { !fired.contains($0) && deployedAt.addingTimeInterval(Double($0) * 60) <= now }.sorted()
    }

    public static func allFired(offsetsMinutes: [Int], fired: Set<Int>) -> Bool {
        Set(offsetsMinutes).isSubset(of: fired)
    }
}
