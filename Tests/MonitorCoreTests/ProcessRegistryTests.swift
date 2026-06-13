import XCTest
@testable import MonitorCore
final class ProcessRegistryTests: XCTestCase {
    func testRegisterUnregister() {
        let r = ProcessRegistry()
        r.register(111); r.register(222)
        XCTAssertEqual(Set(r.livePIDs), [111, 222])
        r.unregister(111)
        XCTAssertEqual(Set(r.livePIDs), [222])
    }
    func testTerminateAllKillsRealProcess() async {
        // spawn a real long sleep, register it, terminateAll, assert it dies
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["30"]
        try? p.run()
        let pid = p.processIdentifier
        let r = ProcessRegistry()
        r.register(pid)
        r.terminateAll()
        // give the signal a moment to be delivered
        for _ in 0..<50 { if !p.isRunning { break }; try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(p.isRunning, "sleep should have been terminated")
        r.unregister(pid)
    }
}
