import XCTest
@testable import MonitorCore
final class SchedulerTests: XCTestCase {
    func d(_ s: String) -> Date {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.timeZone = .current; return f.date(from: s)!
    }
    func testNextFire() {
        XCTAssertEqual(Scheduler.nextFire(after: d("2026-06-13 09:00"), hour: 12, minute: 3), d("2026-06-13 12:03"))
        XCTAssertEqual(Scheduler.nextFire(after: d("2026-06-13 13:00"), hour: 12, minute: 3), d("2026-06-14 12:03"))
    }
    func testIsDue() {
        XCTAssertTrue(Scheduler.isDue(now: d("2026-06-13 12:10"), hour: 12, minute: 3, lastScheduledRun: d("2026-06-12 12:03")))
        XCTAssertFalse(Scheduler.isDue(now: d("2026-06-13 12:10"), hour: 12, minute: 3, lastScheduledRun: d("2026-06-13 12:04")))
        XCTAssertFalse(Scheduler.isDue(now: d("2026-06-13 11:00"), hour: 12, minute: 3, lastScheduledRun: d("2026-06-12 12:03")))
    }
    func testCatchUp() {
        let now = d("2026-06-13 15:00")
        XCTAssertTrue(Scheduler.shouldCatchUp(lastScheduledRun: nil, now: now))
        XCTAssertTrue(Scheduler.shouldCatchUp(lastScheduledRun: now.addingTimeInterval(-25*3600), now: now))
        XCTAssertFalse(Scheduler.shouldCatchUp(lastScheduledRun: now.addingTimeInterval(-23*3600), now: now))
    }
    func testDueCheckpoints() {
        let dep = d("2026-06-13 12:00")
        XCTAssertEqual(Scheduler.dueCheckpoints(deployedAt: dep, now: d("2026-06-13 12:35"),
            offsetsMinutes: [5,10,30,60,240], fired: []), [5,10,30])
        XCTAssertEqual(Scheduler.dueCheckpoints(deployedAt: dep, now: d("2026-06-13 12:35"),
            offsetsMinutes: [5,10,30,60,240], fired: [5,10]), [30])
        XCTAssertTrue(Scheduler.allFired(offsetsMinutes: [5,10], fired: [5,10]))
    }
}
