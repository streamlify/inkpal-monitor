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
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 14:05"), lastRun: nil), 0)                       // never run → caller fires first run
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 14:40"), lastRun: d("2026-06-16 14:05")), 0)     // same clock hour
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 15:05"), lastRun: d("2026-06-16 14:50")), 1)     // one boundary
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 16:01"), lastRun: d("2026-06-16 14:10")), 2)     // crossed 15:00 & 16:00 (<2h elapsed)
        XCTAssertEqual(Scheduler.missedHours(now: d("2026-06-16 18:40"), lastRun: d("2026-06-16 15:10")), 3)
    }
}
