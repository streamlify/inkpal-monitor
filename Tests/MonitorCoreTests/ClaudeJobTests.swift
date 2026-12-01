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
        XCTAssertEqual(c.args[mi + 1], "sonnet")          // Headless Claude analysis stays on Sonnet.
        let oi = c.args.firstIndex(of: "--output-format")!
        XCTAssertEqual(c.args[oi + 1], "json")
        XCTAssertFalse(c.args.contains("--tools"))
        XCTAssertFalse(c.args.contains("--max-turns"))
        let ai = c.args.firstIndex(of: "--allowedTools")!
        XCTAssertEqual(c.args[ai + 1], "Bash")
        XCTAssertTrue(c.args.contains("acceptEdits"))
        XCTAssertTrue(c.stdin!.contains("24"))
    }

    func testDefaultAnalysisToolPreferenceIsCodex() {
        XCTAssertEqual(Defaults.analysisTool, .codex)
    }

    func testCodexAnalysisArgsAndPrompt() async {
        let mock = MockCommandRunner(stdout: "done")
        let job = AnalysisJob(runner: mock, serverRepoPath: "/repo", tool: .codex)
        let o = await job.runAnalysis(windowHours: 1, trigger: "scheduled")
        XCTAssertTrue(o.ok)
        let c = mock.calls[0]
        XCTAssertEqual(c.exe, "codex")
        XCTAssertEqual(c.cwd, "/repo")
        XCTAssertEqual(c.args, ["--ask-for-approval", "never", "exec", "-m", "gpt-6.2-sol", "-c", "model_reasoning_effort=medium", "--cd", "/repo", "--sandbox", "danger-full-access", "-"])
        XCTAssertTrue(c.stdin!.contains(".claude/skills/IP_Error_Analysis/SKILL.md"))
        XCTAssertTrue(c.stdin!.contains("RunRecord"))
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

    // automatic prompts freeze the exact span at composition time and hand it to the script verbatim
    func testPromptFreezesSpan() {
        let f = ISO8601DateFormatter()
        let anchor = f.date(from: "2026-06-17T12:34:56Z")!
        let p = AnalysisJob.analysisPrompt(windowHours: 3, trigger: "catchup", tool: .claudeCode, anchor: anchor)
        XCTAssertTrue(p.contains("--start 2026-06-17T09:00:00Z"))
        XCTAssertTrue(p.contains("--end 2026-06-17T12:00:00Z"))
        XCTAssertTrue(p.contains("--trigger catchup"))
        XCTAssertTrue(p.contains("analyze_hourly.py"))
    }

    func testScheduledIntervalPromptSplitsByHour() async {
        let mock = MockCommandRunner(stdout: envelope("ok"))
        let job = ClaudeJob(runner: mock, serverRepoPath: "/r")
        _ = await job.runAnalysis(windowHours: 4, trigger: "scheduled")
        let stdin = mock.calls[0].stdin!
        XCTAssertTrue(stdin.contains("定时间隔"))
        XCTAssertTrue(stdin.contains("共 4 份"))
        XCTAssertTrue(stdin.contains("按小时拆分"))
        XCTAssertTrue(stdin.contains("trigger=scheduled"))
    }

    func testJobGateSerializes() async {
        let gate = JobGate()
        let first = await gate.tryAcquire(); let second = await gate.tryAcquire()
        XCTAssertTrue(first); XCTAssertFalse(second)
        await gate.release(); let third = await gate.tryAcquire()
        XCTAssertTrue(third)
    }
    func testDailySummaryRunsCodexOnTheDaySkillWithExplicitPaths() async {
        let mock = MockCommandRunner(stdout: "done")
        let job = AnalysisJob(runner: mock, serverRepoPath: "/repo", tool: .codex)
        let iso = ISO8601DateFormatter()
        let start = iso.date(from: "2026-06-15T14:00:00Z")!, end = iso.date(from: "2026-06-16T14:00:00Z")!
        let o = await job.runDailySummary(day: "2026-06-16", start: start, end: end)
        XCTAssertTrue(o.ok)
        let c = mock.calls[0]
        XCTAssertEqual(c.exe, "codex")
        XCTAssertEqual(c.cwd, "/repo")
        XCTAssertEqual(c.args, AnalysisJob.codexArgs(serverRepoPath: "/repo"))
        XCTAssertTrue(c.stdin!.contains(".claude/skills/IP_Error_Analysis/SKILL.md"))
        XCTAssertTrue(c.stdin!.contains("Daily"))
        XCTAssertTrue(c.stdin!.contains("D=2026-06-16"))
        XCTAssertTrue(c.stdin!.contains("UTC [2026-06-15T14:00:00Z, 2026-06-16T14:00:00Z)，应有 24 个小时"))
        XCTAssertTrue(c.stdin!.contains(Paths.runsDir.path))
        XCTAssertTrue(c.stdin!.contains(Paths.dailyDir.appendingPathComponent("2026-06-16.json").path))
    }
    func testFetchLogsRunsTheHourlyScriptWithoutAnLLM() async {
        let mock = MockCommandRunner(stdout: "WROTE 2 record(s)")
        let job = AnalysisJob(runner: mock, serverRepoPath: "/repo", tool: .codex)
        let anchor = ISO8601DateFormatter().date(from: "2026-06-16T03:20:00Z")!
        let o = await job.fetchLogs(windowHours: 2, trigger: "catchup", anchor: anchor)
        XCTAssertTrue(o.ok)
        let c = mock.calls[0]
        XCTAssertEqual(c.exe, "python3")
        XCTAssertEqual(c.cwd, "/repo")
        XCTAssertNil(c.stdin)
        XCTAssertEqual(c.args, [".claude/skills/IP_Error_Analysis/scripts/analyze_hourly.py",
                                "--start", "2026-06-16T01:00:00Z", "--end", "2026-06-16T03:00:00Z", "--trigger", "catchup"])
    }
}
