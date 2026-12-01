import XCTest
@testable import MonitorCore
final class SchedulerTests: XCTestCase {
    func d(_ s: String) -> Date {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.timeZone = .current; return f.date(from: s)!
    }
    func testHourStart() {
        XCTAssertEqual(Scheduler.hourStart(d("2026-06-16 14:37")), d("2026-06-16 14:00"))
        XCTAssertEqual(Scheduler.hourStart(d("2026-06-16 14:00")), d("2026-06-16 14:00"))
    }
    func testMissedHours() {
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 14:05"), lastRun: nil), 0)                       // The caller fires the first run.
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 14:40"), lastRun: d("2026-06-16 14:05")), 0)     // Same clock hour.
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 15:05"), lastRun: d("2026-06-16 14:50")), 1)     // One boundary.
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 16:01"), lastRun: d("2026-06-16 14:10")), 2)     // Crossed 15:00 and 16:00.
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 18:40"), lastRun: d("2026-06-16 15:10")), 3)
    }
    func testNightQuietHours() {
        XCTAssertFalse(Scheduler.isNightQuietHours(d("2026-06-16 23:59")))
        XCTAssertTrue(Scheduler.isNightQuietHours(d("2026-06-17 00:00")))
        XCTAssertTrue(Scheduler.isNightQuietHours(d("2026-06-17 07:59")))
        XCTAssertFalse(Scheduler.isNightQuietHours(d("2026-06-17 08:00")))
    }
    func testAllowedMonitorIntervals() {
        XCTAssertEqual(Scheduler.allowedMonitorIntervals, [1, 2, 4, 8])
    }
    func testDueMonitorHoursRespectsConfiguredInterval() {
        XCTAssertNil(Scheduler.dueMonitorHours(now: d("2026-06-16 13:01"), lastScheduledEnd: d("2026-06-16 12:00"), configuredIntervalHours: 2))
        XCTAssertEqual(Scheduler.dueMonitorHours(now: d("2026-06-16 14:01"), lastScheduledEnd: d("2026-06-16 12:00"), configuredIntervalHours: 2), 2)
        XCTAssertNil(Scheduler.dueMonitorHours(now: d("2026-06-16 15:01"), lastScheduledEnd: d("2026-06-16 12:00"), configuredIntervalHours: 4))
        XCTAssertEqual(Scheduler.dueMonitorHours(now: d("2026-06-16 16:01"), lastScheduledEnd: d("2026-06-16 12:00"), configuredIntervalHours: 4), 4)
    }
    func testDueMonitorHoursRetriesAFailedRunOncePerClockHour() {
        let failed = d("2026-06-16 14:01")
        XCTAssertNil(Scheduler.dueMonitorHours(now: d("2026-06-16 14:02"), lastScheduledEnd: d("2026-06-16 12:00"), lastFailedAttempt: failed, configuredIntervalHours: 2))
        XCTAssertNil(Scheduler.dueMonitorHours(now: d("2026-06-16 14:59"), lastScheduledEnd: d("2026-06-16 12:00"), lastFailedAttempt: failed, configuredIntervalHours: 2))
        XCTAssertEqual(Scheduler.dueMonitorHours(now: d("2026-06-16 15:00"), lastScheduledEnd: d("2026-06-16 12:00"), lastFailedAttempt: failed, configuredIntervalHours: 2), 3)
        XCTAssertNil(Scheduler.dueMonitorHours(now: d("2026-06-16 14:02"), lastScheduledEnd: nil, lastFailedAttempt: failed, configuredIntervalHours: 1))   // A failed first run must not loop either.
    }
    func testDueMonitorHoursHoldsNightUntilEight() {
        XCTAssertNil(Scheduler.dueMonitorHours(now: d("2026-06-17 07:59"), lastScheduledEnd: d("2026-06-16 23:00"), configuredIntervalHours: 1))
        XCTAssertEqual(Scheduler.dueMonitorHours(now: d("2026-06-17 08:00"), lastScheduledEnd: d("2026-06-16 23:00"), configuredIntervalHours: 1), 9)
    }
    func testDueMonitorHoursFirstRunSkipsNight() {
        XCTAssertNil(Scheduler.dueMonitorHours(now: d("2026-06-17 03:00"), lastScheduledEnd: nil, configuredIntervalHours: 1))
        XCTAssertEqual(Scheduler.dueMonitorHours(now: d("2026-06-17 08:00"), lastScheduledEnd: nil, configuredIntervalHours: 1), 1)
    }
}
