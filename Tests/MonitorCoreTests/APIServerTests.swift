import XCTest
import Network
@testable import MonitorCore
final class APIServerTests: XCTestCase {
    func makeDirs() -> (web: URL, runs: URL, watch: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("srv-\(UUID().uuidString)")
        let web = base.appendingPathComponent("web"), runs = base.appendingPathComponent("runs"), watch = base.appendingPathComponent("watch")
        for d in [web, runs, watch] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try! "<h1>dash</h1>".write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try! #"{"id":"r1"}"#.write(to: runs.appendingPathComponent("2026-06-13T1118.json"), atomically: true, encoding: .utf8)
        return (web, runs, watch)
    }
    func get(_ port: UInt16, _ path: String) async throws -> (Int, String) {
        let (d, resp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        return ((resp as! HTTPURLResponse).statusCode, String(decoding: d, as: UTF8.self))
    }
    func testServesStaticAndApi() async throws {
        let dirs = makeDirs()
        let server = APIServer(webRoot: dirs.web, runsDir: dirs.runs, watchDir: dirs.watch)
        let port = try server.start(); defer { server.stop() }
        var (code, body) = try await get(port, "/")
        XCTAssertEqual(code, 200); XCTAssertTrue(body.contains("dash"))
        (code, body) = try await get(port, "/api/runs.json")
        XCTAssertEqual(code, 200); XCTAssertTrue(body.contains("\"r1\""))
        (code, body) = try await get(port, "/api/watch-sessions.json")
        XCTAssertEqual(code, 200); XCTAssertEqual(body, "[]")
        (code, _) = try await get(port, "/nope.js")
        XCTAssertEqual(code, 404)
    }
    func testFragmentedRequestHeader() async throws {
        let dirs = makeDirs()
        let server = APIServer(webRoot: dirs.web, runsDir: dirs.runs, watchDir: dirs.watch)
        let port = try server.start(); defer { server.stop() }
        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        conn.start(queue: .global())
        conn.send(content: Data("GET /api/runs.json HT".utf8), completion: .contentProcessed { _ in })
        try await Task.sleep(nanoseconds: 100_000_000)
        conn.send(content: Data("TP/1.1\r\nHost: x\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        let body: String = try await withCheckedThrowingContinuation { cont in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, _, _ in
                cont.resume(returning: d.map { String(decoding: $0, as: UTF8.self) } ?? "")
            }
        }
        XCTAssertTrue(body.contains("\"r1\""), body)
        conn.cancel()
    }
}
