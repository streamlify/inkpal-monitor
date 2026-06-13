import XCTest
@testable import MonitorCore
final class CommandRunnerTests: XCTestCase {
    func testEcho() async {
        let r = await ProcessCommandRunner().run("/bin/echo", ["hi"], stdin: nil, cwd: nil, timeout: nil)
        XCTAssertEqual(r.exitCode, 0); XCTAssertEqual(r.stdout, "hi\n"); XCTAssertTrue(r.ok)
    }
    func testNonZero() async {
        let r = await ProcessCommandRunner().run("/bin/sh", ["-c", "exit 3"], stdin: nil, cwd: nil, timeout: nil)
        XCTAssertEqual(r.exitCode, 3); XCTAssertFalse(r.ok)
    }
    func testLargeStdinNoDeadlock() async {
        let big = String(repeating: "x", count: 1_000_000)
        let r = await ProcessCommandRunner().run("/bin/cat", [], stdin: big, cwd: nil, timeout: nil)
        XCTAssertEqual(r.stdout.count, big.count)
    }
    func testTimeoutKills() async {
        let r = await ProcessCommandRunner().run("/bin/sleep", ["5"], stdin: nil, cwd: nil, timeout: 0.4)
        XCTAssertTrue(r.timedOut); XCTAssertFalse(r.ok)
    }
    func testFastExitNotFalseTimeout() async {
        let r = await ProcessCommandRunner().run("/bin/echo", ["ok"], stdin: nil, cwd: nil, timeout: 5)
        XCTAssertFalse(r.timedOut); XCTAssertTrue(r.ok)
    }
}
