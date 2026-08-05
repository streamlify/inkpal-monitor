import XCTest
@testable import MonitorCore
final class RunStoreTests: XCTestCase {
    func tmp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("rs-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d
    }
    func write(_ dir: URL, _ name: String, _ json: String) {
        try! json.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    func testAggregatesRawByName() throws {
        let d = tmp()
        write(d, "2026-06-12T1203.json", #"{"id":"2026-06-12T1203","status":"ok"}"#)
        write(d, "2026-06-13T1203.json", #"{"id":"2026-06-13T1203","status":"attention"}"#)
        write(d, "notes.txt", "ignore me")
        let data = RunStore.aggregatedJSON(dir: d)
        let arr = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        XCTAssertEqual(arr.count, 2)
        XCTAssertEqual(arr[0]["id"] as? String, "2026-06-12T1203")
        XCTAssertEqual(arr[1]["status"] as? String, "attention")
    }
    func testEmptyDirGivesEmptyArray() {
        XCTAssertEqual(String(decoding: RunStore.aggregatedJSON(dir: tmp()), as: UTF8.self), "[]")
    }
    func testSkipsCorruptFile() throws {
        let d = tmp()
        write(d, "good.json", #"{"id":"a"}"#); write(d, "bad.json", "{not json")
        let arr = try JSONSerialization.jsonObject(with: RunStore.aggregatedJSON(dir: d)) as! [[String: Any]]
        XCTAssertEqual(arr.count, 1)
    }
    func testAggregationSkipsFutureWindow() throws {
        let d = tmp()
        let f = ISO8601DateFormatter()
        let now = f.date(from: "2026-06-17T12:30:00Z")!
        write(d, "past.json", #"{"id":"past","window":{"endUTC":"2026-06-17T12:00:00Z"}}"#)
        write(d, "future.json", #"{"id":"future","window":{"endUTC":"2026-06-17T13:00:00Z"}}"#)
        let data = RunStore.aggregatedJSON(dir: d, now: now)
        let arr = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        XCTAssertEqual(arr.map { $0["id"] as? String }, ["past"])
    }
    func testLatestSummary() {
        let d = tmp()
        write(d, "2026-06-12T1203.json", #"{"id":"2026-06-12T1203","status":"ok","window":{"hours":24},"attentionItems":[]}"#)
        write(d, "2026-06-13T1118.json", #"{"id":"2026-06-13T1118","status":"attention","window":{"hours":1},"attentionItems":["x","y"]}"#)
        let s = RunStore.latestRunSummary(dir: d)!
        XCTAssertEqual(s.id, "2026-06-13T1118"); XCTAssertEqual(s.status, "attention")
        XCTAssertEqual(s.windowHours, 1); XCTAssertEqual(s.attentionCount, 2)
    }
    // a same-hour manual file (later filename) must NOT out-rank a fresh hourly write with later coverage
    func testLatestByCoverageNotFilename() {
        let d = tmp()
        write(d, "2026-06-16T2045.json", #"{"id":"2026-06-16T2045","status":"ok","window":{"hours":1,"endUTC":"2026-06-16T20:45:00Z"},"attentionItems":[]}"#)
        write(d, "2026-06-16T2000.json", #"{"id":"2026-06-16T2000","status":"attention","window":{"hours":1,"endUTC":"2026-06-16T21:00:00Z"},"attentionItems":["a"]}"#)
        let s = RunStore.latestRunSummary(dir: d)!
        XCTAssertEqual(s.id, "2026-06-16T2000")   // later endUTC wins despite earlier filename
        XCTAssertEqual(s.status, "attention"); XCTAssertEqual(s.attentionCount, 1)
    }
    func testLatestSummarySkipsFutureWindow() {
        let d = tmp()
        let f = ISO8601DateFormatter()
        let now = f.date(from: "2026-06-17T12:30:00Z")!
        write(d, "past.json", #"{"id":"past","status":"attention","window":{"hours":1,"endUTC":"2026-06-17T12:00:00Z"},"attentionItems":["a"]}"#)
        write(d, "future.json", #"{"id":"future","status":"ok","window":{"hours":1,"endUTC":"2026-06-17T13:00:00Z"},"attentionItems":[]}"#)
        let summary = RunStore.latestRunSummary(dir: d, now: now)
        XCTAssertEqual(summary?.id, "past")
        XCTAssertEqual(summary?.status, "attention")
    }
    func testWatermarkContiguousCoverage() {
        let d = tmp()
        // scheduled + catchup hourly runs → counted; manual + a longer-window run → ignored
        write(d, "2026-06-17T1000.json", #"{"id":"2026-06-17T1000","trigger":"catchup","window":{"hours":1,"endUTC":"2026-06-17T11:00:00Z"}}"#)
        write(d, "2026-06-17T1100.json", #"{"id":"2026-06-17T1100","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T12:00:00Z"}}"#)
        write(d, "2026-06-17T1230.json", #"{"id":"2026-06-17T1230","trigger":"manual","window":{"hours":1,"endUTC":"2026-06-17T13:30:00Z"}}"#)
        write(d, "2026-06-17T0000.json", #"{"id":"2026-06-17T0000","trigger":"manual","window":{"hours":24,"endUTC":"2026-06-17T23:59:00Z"}}"#)
        let f = ISO8601DateFormatter()
        XCTAssertEqual(RunStore.scheduledCoverageWatermark(dir: d), f.date(from: "2026-06-17T12:00:00Z"))  // contiguous → latest end; manual ignored
        XCTAssertNil(RunStore.scheduledCoverageWatermark(dir: tmp()))
    }
    func testWatermarkSkipsFutureWindow() {
        let d = tmp()
        let f = ISO8601DateFormatter()
        let now = f.date(from: "2026-06-17T12:30:00Z")!
        write(d, "past.json", #"{"id":"past","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T12:00:00Z"}}"#)
        write(d, "future.json", #"{"id":"future","trigger":"catchup","window":{"hours":1,"endUTC":"2026-06-17T13:00:00Z"}}"#)
        XCTAssertEqual(RunStore.scheduledCoverageWatermark(dir: d, now: now), f.date(from: "2026-06-17T12:00:00Z"))
    }
    // partial batch: hours 10,11,12 owed but only 10 and 12 written → watermark stops at the gap start (11:00)
    func testWatermarkStopsAtGap() {
        let d = tmp()
        write(d, "2026-06-17T1000.json", #"{"id":"2026-06-17T1000","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T11:00:00Z"}}"#)
        write(d, "2026-06-17T1200.json", #"{"id":"2026-06-17T1200","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T13:00:00Z"}}"#)
        let f = ISO8601DateFormatter()
        XCTAssertEqual(RunStore.scheduledCoverageWatermark(dir: d), f.date(from: "2026-06-17T11:00:00Z"))
    }
    // the oldest gap wins when several are missing (owed 4, only the last written)
    func testWatermarkOldestGapWins() {
        let d = tmp()
        write(d, "2026-06-17T0900.json", #"{"id":"2026-06-17T0900","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T10:00:00Z"}}"#)
        write(d, "2026-06-17T1300.json", #"{"id":"2026-06-17T1300","trigger":"catchup","window":{"hours":1,"endUTC":"2026-06-17T14:00:00Z"}}"#)
        let f = ISO8601DateFormatter()
        // hours ending 11,12,13 are missing → coverage stops at 10:00 (start of the oldest gap)
        XCTAssertEqual(RunStore.scheduledCoverageWatermark(dir: d), f.date(from: "2026-06-17T10:00:00Z"))
    }
    // a gap exactly 24h before the latest is beyond the 24h catch-up horizon — unfillable, must be ignored
    func testWatermarkIgnoresGapAtCatchupHorizon() {
        let d = tmp()
        let f = ISO8601DateFormatter()
        let latest = f.date(from: "2026-06-18T12:00:00Z")!
        // earliest at latest-25h, gap at latest-24h, hours latest-23h...latest all covered
        for k in [25] + Array(0...23) {
            let end = f.string(from: latest.addingTimeInterval(TimeInterval(-3600 * k)))
            write(d, "h\(k).json", #"{"id":"h\#(k)","trigger":"scheduled","window":{"hours":1,"endUTC":"\#(end)"}}"#)
        }
        XCTAssertEqual(RunStore.scheduledCoverageWatermark(dir: d), latest)
    }
    // gaps before the earliest record are pre-install history, not misses
    func testWatermarkIgnoresPreHistory() {
        let d = tmp()
        write(d, "2026-06-17T2000.json", #"{"id":"2026-06-17T2000","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T21:00:00Z"}}"#)
        write(d, "2026-06-17T2100.json", #"{"id":"2026-06-17T2100","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T22:00:00Z"}}"#)
        let f = ISO8601DateFormatter()
        XCTAssertEqual(RunStore.scheduledCoverageWatermark(dir: d), f.date(from: "2026-06-17T22:00:00Z"))
    }
    func testHasCompleteRun() {
        let d = tmp()
        let f = ISO8601DateFormatter()
        let before = Date()
        write(d, "2026-06-17T1000.json", #"{"id":"2026-06-17T1000","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T11:00:00Z"}}"#)
        write(d, "2026-06-17T1100.json", #"{"id":"2026-06-17T1100","trigger":"scheduled","window":{"hours":1,"endUTC":"2026-06-17T12:00:00Z"}}"#)
        let both = [f.date(from: "2026-06-17T11:00:00Z")!, f.date(from: "2026-06-17T12:00:00Z")!]
        XCTAssertTrue(RunStore.hasCompleteRun(dir: d, expectedHourEnds: both, since: before))
        // one expected hour missing → the whole batch reads as failure
        let three = both + [f.date(from: "2026-06-17T13:00:00Z")!]
        XCTAssertFalse(RunStore.hasCompleteRun(dir: d, expectedHourEnds: three, since: before))
        // stale records (written before the run started) don't count
        XCTAssertFalse(RunStore.hasCompleteRun(dir: d, expectedHourEnds: both, since: Date().addingTimeInterval(3600)))
        XCTAssertFalse(RunStore.hasCompleteRun(dir: d, expectedHourEnds: [], since: before))
    }
    func testHasFreshRecord() {
        let d = tmp()
        let before = Date()
        write(d, "2026-06-16T2000.json", #"{"id":"2026-06-16T2000"}"#)
        XCTAssertTrue(RunStore.hasFreshRecord(dir: d, since: before))
        XCTAssertFalse(RunStore.hasFreshRecord(dir: d, since: Date().addingTimeInterval(3600)))
        // a fresh-but-corrupt write must not count as success (dashboard would skip it)
        let d2 = tmp(); let t = Date()
        write(d2, "bad.json", "{not json")
        XCTAssertFalse(RunStore.hasFreshRecord(dir: d2, since: t))
    }
}
