import XCTest
@testable import MonitorCore

final class ActiveWatchTests: XCTestCase {
    func testShortNameAndId() {
        let dep = Date(timeIntervalSince1970: 1_781_000_000)
        let w = ActiveWatch(revision: "inkpal-oct20-00427-x7q", deployedAt: dep, startedAt: dep,
                            offsetsMinutes: [5, 10, 30, 60, 240], firedOffsets: [])
        XCTAssertTrue(w.id.hasSuffix("-00427-x7q") || w.id.contains("00427"))
        XCTAssertTrue(w.sessionFileName.hasSuffix(".json"))
    }
    func testRoundTripCodable() throws {
        let dep = Date(timeIntervalSince1970: 1_781_000_000)
        var w = ActiveWatch(revision: "r-1", deployedAt: dep, startedAt: dep, offsetsMinutes: [5, 10], firedOffsets: [])
        w.firedOffsets = [5]
        let back = try JSONDecoder().decode(ActiveWatch.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(back, w)
        XCTAssertFalse(w.isComplete)
        w.firedOffsets = [5, 10]
        XCTAssertTrue(w.isComplete)
    }
    func testReloadOnlyTriggersUnfiredOffsets() {
        // after reload mid-session, dueCheckpoints excludes already-fired ones
        let dep = Date(timeIntervalSince1970: 1_781_000_000)
        let w = ActiveWatch(revision: "r", deployedAt: dep, startedAt: dep, offsetsMinutes: [5, 10, 30], firedOffsets: [5, 10])
        let due = Scheduler.dueCheckpoints(deployedAt: dep, now: dep.addingTimeInterval(3600),
                                           offsetsMinutes: w.offsetsMinutes, fired: Set(w.firedOffsets))
        XCTAssertEqual(due, [30])
    }
    func testOffsetLabelsAndFinal() {
        let dep = Date(timeIntervalSince1970: 1_781_000_000)
        let w = ActiveWatch(revision: "r", deployedAt: dep, startedAt: dep, offsetsMinutes: [5, 60, 240], firedOffsets: [])
        XCTAssertEqual(w.scheduleLabels, ["+5m", "+1h", "+4h"])
        XCTAssertTrue(w.isFinalOffset(240))
        XCTAssertFalse(w.isFinalOffset(5))
    }
}
