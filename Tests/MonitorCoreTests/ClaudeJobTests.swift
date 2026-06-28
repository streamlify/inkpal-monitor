import XCTest
@testable import MonitorCore

final class ClaudeJobTests: XCTestCase {
    func envelope(_ result: String, sid: String = "s1", isErr: Bool = false) -> String {
        String(data: try! JSONSerialization.data(withJSONObject:
            ["result": result, "session_id": sid, "is_error": isErr]), encoding: .utf8)!
    }

    func testAnalysisArgsAndCwd() async {
        let mock = MockCommandRunner(stdout: envelope("done"))
        let job = ClaudeJob(runner: mock, serverRepoPath: "/repo")
        let o = await job.runAnalysis(windowHours: 24, trigger: "scheduled")
        XCTAssertTrue(o.ok); XCTAssertEqual(o.sessionId, "s1")
        let c = mock.calls[0]
        XCTAssertEqual(c.exe, "claude"); XCTAssertEqual(c.cwd, "/repo")
        XCTAssertEqual(c.args.first, "-p")
        let mi = c.args.firstIndex(of: "--model")!
        XCTAssertEqual(c.args[mi + 1], "sonnet")          // headless 分析固定用 sonnet
        let oi = c.args.firstIndex(of: "--output-format")!
        XCTAssertEqual(c.args[oi + 1], "json")
        XCTAssertFalse(c.args.contains("--tools"))
        XCTAssertFalse(c.args.contains("--max-turns"))
        let ai = c.args.firstIndex(of: "--allowedTools")!
        XCTAssertEqual(c.args[ai + 1], "Bash")
        XCTAssertTrue(c.args.contains("acceptEdits"))
        XCTAssertTrue(c.stdin!.contains("24"))
    }

    func testIsErrorEnvelopeNotOk() async {
        let job = ClaudeJob(runner: MockCommandRunner(stdout: envelope("boom", isErr: true)), serverRepoPath: "/r")
        let o = await job.runAnalysis(windowHours: 1, trigger: "manual")
        XCTAssertFalse(o.ok)
    }

    func testNonZeroExitNotOk() async {
        let job = ClaudeJob(runner: MockCommandRunner([CommandResult(exitCode: 1, stdout: "", stderr: "x", timedOut: false)]), serverRepoPath: "/r")
        let outcome = await job.runAnalysis(windowHours: 1, trigger: "manual")
        XCTAssertFalse(outcome.ok)
    }

    func testCatchUpPromptSplitsByHour() async {
        let mock = MockCommandRunner(stdout: envelope("ok"))
        let job = ClaudeJob(runner: mock, serverRepoPath: "/r")
        _ = await job.runAnalysis(windowHours: 3, trigger: "catchup")
        let stdin = mock.calls[0].stdin!
        XCTAssertTrue(stdin.contains("3"))
        XCTAssertTrue(stdin.contains("补抓"))
        XCTAssertTrue(stdin.contains("完整自然小时"))
    }

    func testScheduledPromptIsHourly() async {
        let mock = MockCommandRunner(stdout: envelope("ok"))
        let job = ClaudeJob(runner: mock, serverRepoPath: "/r")
        _ = await job.runAnalysis(windowHours: 1, trigger: "scheduled")
        let stdin = mock.calls[0].stdin!
        XCTAssertTrue(stdin.contains("不写 Obsidian"))
        XCTAssertTrue(stdin.contains("Slow Stream"))
    }

    func testJobGateSerializes() async {
        let gate = JobGate()
        let first = await gate.tryAcquire(); let second = await gate.tryAcquire()
        XCTAssertTrue(first); XCTAssertFalse(second)
        await gate.release(); let third = await gate.tryAcquire()
        XCTAssertTrue(third)
    }
}
