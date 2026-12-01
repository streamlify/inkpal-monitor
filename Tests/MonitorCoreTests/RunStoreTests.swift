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
    // ---- indexRecord: the dashboard's first-paint projection ----
    private static let fullRecord = #"""
    {"id":"2026-09-14T2100","schemaVersion":1,"status":"attention","trigger":"scheduled",
     "startedAt":"2026-09-14T12:01:06Z","revision":"inkpal-oct20-00981-wil",
     "window":{"startUTC":"2026-09-14T11:00:00Z","endUTC":"2026-09-14T12:00:00Z","hours":1},
     "errorCategories":[{"key":"empty","name":"空响应","count":43,"severity":"warning",
                         "ratePerHour":43.0,"trend":"flat","userImpact":"retry 兜住","verdict":"needs_attention"}],
     "latency":{"p50s":4.1,"p95s":22.5,"p99s":51.0,"slowStreamCount":7,"slowNonStreamCount":2,
                "slowNonStreamMedianS":9.1,"reading":"集中在个别 lane",
                "slowestLane":{"model":"glm-4.6","provider":"Z.AI","tps":0.9},
                "slowLanes":[{"model":"glm-4.6","provider":"Z.AI","count":7,"tps":0.9},
                             {"model":"kimi-k2","provider":"novita","count":0}]},
     "attentionItems":["a","b"],"comparisonNote":"与上一小时持平","traffic":{"requests":1200},
     "extract":{"accepted":11,"acceptedRules":[{"instruction":"long prose"}]},"fetchNotes":"note","ga4":null}
    """#
    private func indexed(_ json: String) throws -> [String: Any] {
        let out = RunStore.indexRecord(from: Data(json.utf8))
        return try JSONSerialization.jsonObject(with: XCTUnwrap(out)) as! [String: Any]
    }
    func testIndexRecordKeepsChartFieldsAndDropsDetail() throws {
        let o = try indexed(Self.fullRecord)
        XCTAssertEqual(Set(o.keys), ["id", "status", "trigger", "startedAt", "window",
                                     "errorCategories", "latency", "attnCount"])
        let cat = (o["errorCategories"] as! [[String: Any]])[0]
        XCTAssertEqual(Set(cat.keys), ["key", "name", "count", "severity"])
        let lat = o["latency"] as! [String: Any]
        XCTAssertEqual(Set(lat.keys), ["p95s", "p99s", "slowStreamCount", "slowLanes"])
        // cards count attention items; the text itself belongs to the detail fetch
        XCTAssertEqual(o["attnCount"] as? Int, 2)
        XCTAssertNil(o["attentionItems"])
    }
    /// modelSeries() colours lanes by first appearance and never looks at count, so a dropped
    /// zero-count lane would shift every colour after it — and shift them back once the detail loads.
    func testIndexRecordKeepsZeroCountLanesAndTrimsLaneFields() throws {
        let lanes = (try indexed(Self.fullRecord)["latency"] as! [String: Any])["slowLanes"] as! [[String: Any]]
        XCTAssertEqual(lanes.count, 2)
        XCTAssertEqual(lanes.map { $0["count"] as? Int }, [7, 0])
        XCTAssertEqual(Set(lanes[0].keys), ["model", "provider", "count"])
        XCTAssertNil(lanes[0]["tps"])
    }
    /// The projection must stay a strict subset: same keys, same values, so the dashboard renders
    /// either shape with one code path and a failed detail fetch degrades instead of breaking.
    func testIndexRecordIsStrictSubsetExceptAttnCount() throws {
        let full = try JSONSerialization.jsonObject(with: Data(Self.fullRecord.utf8)) as! [String: Any]
        for (k, v) in try indexed(Self.fullRecord) where k != "attnCount" {
            if k == "errorCategories" || k == "latency" { continue }   // checked field-wise above
            XCTAssertEqual(String(describing: v), String(describing: full[k]!), "\(k) diverged")
        }
    }
    func testIndexRecordOmitsAttnCountWhenNoItems() throws {
        XCTAssertNil(try indexed(#"{"id":"a","attentionItems":[]}"#)["attnCount"])
    }
    func testIndexRecordRejectsRecordWithoutId() {
        XCTAssertNil(RunStore.indexRecord(from: Data(#"{"status":"ok"}"#.utf8)))
        XCTAssertNil(RunStore.indexRecord(from: Data("{not json".utf8)))
    }

    func testIndexJSONProjectsEveryRecord() throws {
        let d = tmp()
        write(d, "a.json", #"{"id":"a","status":"ok","extract":{"accepted":3},"attentionItems":["x"]}"#)
        write(d, "b.json", #"{"id":"b","status":"attention"}"#)
        write(d, "bad.json", "{not json")
        let arr = try JSONSerialization.jsonObject(with: RunStore.indexJSON(dir: d)) as! [[String: Any]]
        XCTAssertEqual(arr.map { $0["id"] as? String }, ["a", "b"])
        XCTAssertNil(arr[0]["extract"])
        XCTAssertEqual(arr[0]["attnCount"] as? Int, 1)
    }
    func testIndexJSONSkipsFutureWindow() throws {
        let d = tmp()
        let now = ISO8601DateFormatter().date(from: "2026-06-17T12:30:00Z")!
        write(d, "past.json", #"{"id":"past","window":{"endUTC":"2026-06-17T12:00:00Z"}}"#)
        write(d, "future.json", #"{"id":"future","window":{"endUTC":"2026-06-17T13:00:00Z"}}"#)
        let arr = try JSONSerialization.jsonObject(with: RunStore.indexJSON(dir: d, now: now)) as! [[String: Any]]
        XCTAssertEqual(arr.map { $0["id"] as? String }, ["past"])
    }
    func testRecordByIdReturnsRawBytes() throws {
        let d = tmp()
        write(d, "2026-06-17T1200.json", #"{"id":"2026-06-17T1200","extract":{"accepted":3}}"#)
        let got = try XCTUnwrap(RunStore.record(dir: d, id: "2026-06-17T1200"))
        XCTAssertNotNil((try JSONSerialization.jsonObject(with: got) as? [String: Any])?["extract"])
        XCTAssertNil(RunStore.record(dir: d, id: "nope"))
    }
    /// the id lands in a file path, so anything that could escape the runs directory is refused
    func testRecordByIdRefusesTraversal() {
        let d = tmp()
        write(d, "secret.json", #"{"id":"secret"}"#)
        for bad in ["../secret", "..", "a/b", "a.b", "", String(repeating: "x", count: 65), "a b"] {
            XCTAssertNil(RunStore.record(dir: d, id: bad), "accepted \(bad)")
        }
    }

    func testIndexStampChangesOnNewRecordAndOnTheHour() throws {
        let d = tmp()
        write(d, "a.json", #"{"id":"a"}"#)
        let base = RunStore.indexStamp(dir: d, now: Date(timeIntervalSince1970: 3600))
        XCTAssertEqual(base, RunStore.indexStamp(dir: d, now: Date(timeIntervalSince1970: 3600)))
        // the future-window cut moves with the clock, so the stamp has to move with it too
        XCTAssertNotEqual(base, RunStore.indexStamp(dir: d, now: Date(timeIntervalSince1970: 7200)))
        write(d, "b.json", #"{"id":"b"}"#)
        XCTAssertNotEqual(base, RunStore.indexStamp(dir: d, now: Date(timeIntervalSince1970: 3600)))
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
    func testDailySummaryNeedsAFreshFileForThatDayWithAHeadline() throws {
        let d = tmp()
        let since = Date()
        XCTAssertNil(RunStore.dailySummary(dir: d, day: "2026-06-16"))
        write(d, "2026-06-16.json", #"{"date":"2026-06-16","headline":"平稳，错误率 0.15%"}"#)
        XCTAssertEqual(RunStore.dailySummary(dir: d, day: "2026-06-16", since: since)?.headline, "平稳，错误率 0.15%")
        XCTAssertNil(RunStore.dailySummary(dir: d, day: "2026-06-16", since: since.addingTimeInterval(60)))   // stale
        write(d, "2026-06-16.json", #"{"date":"2026-06-15","headline":"x"}"#)
        XCTAssertNil(RunStore.dailySummary(dir: d, day: "2026-06-16"))                                    // wrong day
        write(d, "2026-06-16.json", #"{"date":"2026-06-16","headline":"  "}"#)
        XCTAssertNil(RunStore.dailySummary(dir: d, day: "2026-06-16"))                                    // blank headline
        write(d, "2026-06-16.json", "{not json")
        XCTAssertNil(RunStore.dailySummary(dir: d, day: "2026-06-16"))
    }
}
