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
    func testLatestSummary() {
        let d = tmp()
        write(d, "2026-06-12T1203.json", #"{"id":"2026-06-12T1203","status":"ok","window":{"hours":24},"attentionItems":[]}"#)
        write(d, "2026-06-13T1118.json", #"{"id":"2026-06-13T1118","status":"attention","window":{"hours":1},"attentionItems":["x","y"]}"#)
        let s = RunStore.latestRunSummary(dir: d)!
        XCTAssertEqual(s.id, "2026-06-13T1118"); XCTAssertEqual(s.status, "attention")
        XCTAssertEqual(s.windowHours, 1); XCTAssertEqual(s.attentionCount, 2)
    }
}
