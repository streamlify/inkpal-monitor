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
        XCTAssertEqual(Array(c.args.prefix(3)), ["-p", "--output-format", "json"])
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

    func testDeployWatchPromptCarriesContext() async {
        let mock = MockCommandRunner(stdout: envelope("ok"))
        let job = ClaudeJob(runner: mock, serverRepoPath: "/r")
        _ = await job.runDeployWatch(revision: "inkpal-oct20-00427-x7q",
            deployedAt: Date(timeIntervalSince1970: 1_781_000_000), offsetLabel: "+30m",
            isFirst: false, isFinal: true, scheduleLabels: ["+5m", "+10m", "+30m"],
            sessionFile: "/data/watch-sessions/abc.json")
        let stdin = mock.calls[0].stdin!
        XCTAssertTrue(stdin.contains("inkpal-oct20-00427-x7q"))
        XCTAssertTrue(stdin.contains("+30m"))
        XCTAssertTrue(stdin.contains("deploy-watch"))
        XCTAssertTrue(stdin.contains("最后一个检查点"))
        XCTAssertTrue(stdin.contains("+5m"))
    }

    func testJobGateSerializes() async {
        let gate = JobGate()
        let first = await gate.tryAcquire(); let second = await gate.tryAcquire()
        XCTAssertTrue(first); XCTAssertFalse(second)
        await gate.release(); let third = await gate.tryAcquire()
        XCTAssertTrue(third)
    }
}
