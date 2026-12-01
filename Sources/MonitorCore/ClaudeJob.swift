import Foundation

public enum AnalysisTool: String, CaseIterable, Hashable, Sendable {
    case claudeCode = "claudeCode"
    case codex = "codex"

    public var displayName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        }
    }
}

public struct AnalysisOutcome: Sendable {
    public var ok: Bool
    public var exitCode: Int32
    public var timedOut: Bool
    public var resultText: String
    public var sessionId: String?
}

public typealias ClaudeOutcome = AnalysisOutcome

public struct AnalysisJob: Sendable {
    let runner: any CommandRunning
    let serverRepoPath: String
    let tool: AnalysisTool

    public init(runner: any CommandRunning, serverRepoPath: String, tool: AnalysisTool = .claudeCode) {
        self.runner = runner; self.serverRepoPath = serverRepoPath; self.tool = tool
    }

    static let claudeArgs = ["-p", "--model", "sonnet", "--output-format", "json", "--permission-mode", "acceptEdits",
                             "--allowedTools", "Bash", "Read", "Write", "Edit"]
    static func codexArgs(serverRepoPath: String) -> [String] {
        ["--ask-for-approval", "never", "exec", "-m", Defaults.codexModel, "-c", "model_reasoning_effort=\(Defaults.codexReasoningEffort)", "--cd", serverRepoPath, "--sandbox", "danger-full-access", "-"]
    }

    /// The analysis prompt — shared by the headless run and the Terminal-visible run (TerminalLauncher).
    /// Scope is the hourly monitoring set: error classification + Slow Stream (with per-model slowLanes)
    /// + latency p95/p99. GA4/fixers are null. `trigger` selects the per-mode rules in SKILL.md.
    /// `anchor` freezes the span at prompt-composition time: automatic runs cover the windowHours
    /// complete clock hours ENDING at hourStart(anchor). The acceptance check (hasCompleteRun) uses
    /// the SAME anchor, so a run that straddles an hour boundary can't be judged against a shifted span.
    public static func analysisPrompt(windowHours: Int, trigger: String) -> String {
        analysisPrompt(windowHours: windowHours, trigger: trigger, tool: .claudeCode)
    }

    /// The deterministic hourly analyzer, relative to the server repo.
    static let hourlyScript = ".claude/skills/IP_Error_Analysis/scripts/analyze_hourly.py"

    /// The `windowHours` complete clock hours ending at hourStart(anchor), as the script's --start/--end.
    static func frozenSpan(windowHours: Int, anchor: Date) -> (start: String, end: String) {
        let fmt = ISO8601DateFormatter()
        let end = Scheduler.hourStart(anchor)
        return (fmt.string(from: end.addingTimeInterval(TimeInterval(-3600 * windowHours))), fmt.string(from: end))
    }

    static func skillInstruction(_ tool: AnalysisTool) -> String {
        switch tool {
        case .claudeCode: "运行 IP_Error_Analysis skill"
        case .codex: "先完整读取并遵循 .claude/skills/IP_Error_Analysis/SKILL.md，然后按该 skill 执行分析"
        }
    }

    /// The once-a-day summary of local day `day`, i.e. [start, end): reads its hourly records, writes daily/<day>.json.
    public static func dailyPrompt(day: String, start: Date, end: Date, tool: AnalysisTool) -> String {
        let fmt = ISO8601DateFormatter()
        let hours = Int(end.timeIntervalSince(start) / 3600)
        let output = Paths.dailyDir.appendingPathComponent("\(day).json").path
        return "\(skillInstruction(tool))：按 SKILL.md 的「Daily」一节写日报，D=\(day)，"
            + "即 UTC [\(fmt.string(from: start)), \(fmt.string(from: end)))，应有 \(hours) 个小时。"
            + "记录目录：\(Paths.runsDir.path)。输出路径：\(output)。只读本地记录，不拉日志、不改 RunRecord。"
    }

    public static func analysisPrompt(windowHours: Int, trigger: String, tool: AnalysisTool, anchor: Date = Date()) -> String {
        let toolInstructions = skillInstruction(tool)
        let (startUTC, endUTC) = frozenSpan(windowHours: windowHours, anchor: anchor)
        let common = """
        \(toolInstructions) 分析生产日志（trigger=\(trigger)）：\
        按 SKILL.md 的定时范围做 error 分类 + Slow Stream（含 slowLanes 按模型分桶）+ 延迟分位 p95/p99，\
        GA4 与 fixers 置 null。务必按「结构化输出」节把结果写入 \
        ~/Library/Application Support/InkPalMonitor/runs/<id>.json。gcloud/bq 按 SKILL.md 的 NO_PROXY 约定调用。
        """
        // ID convention: hourly IDs use the analyzed natural hour's local start timestamp
        // (YYYY-MM-DDTHH00), and window.startUTC/endUTC cover [hour start, next hour).
        let autoSpan = " 窗口已冻结为 \(startUTC) → \(endUTC)（最近 \(windowHours) 个已结束的完整自然小时）——"
            + "直接把这两个值传给技能内脚本：python3 \(hourlyScript)"
            + " --start \(startUTC) --end \(endUTC) --trigger \(trigger)，不要自己重新计算整点。"
        switch trigger {
        case "catchup":
            return common + autoSpan + " 补抓模式：每个 [整点, 下一整点) 各写一份"
                + " RunRecord（window.hours=1、startUTC/endUTC 为该小时边界、id 为该小时**起点**整点 YYYY-MM-DDTHH00），"
                + "共 \(windowHours) 份，不写 Obsidian。可以一次拉取整个跨度的数据，但必须按小时拆分分类并分别写文件。"
        case "scheduled":
            if windowHours == 1 {
                return common + autoSpan + " 定时小时运行：分析【刚结束】的那个完整自然小时，window.hours=1、"
                    + "startUTC/endUTC 为该小时边界、id 为该小时**起点**整点 YYYY-MM-DDTHH00，只写一份 RunRecord，不写 Obsidian。"
            }
            return common + autoSpan + " 定时间隔运行：每个 [整点, 下一整点) 各写一份"
                + " RunRecord（trigger=scheduled、window.hours=1、startUTC/endUTC 为该小时边界、id 为该小时**起点**整点 YYYY-MM-DDTHH00），"
                + "共 \(windowHours) 份，不写 Obsidian。可以一次拉取整个跨度的数据，但必须按小时拆分分类并分别写文件。"
        default:
            return common + " 手动运行：window.hours=\(windowHours)、id=当前时间戳，写 RunRecord（trigger=manual）。"
        }
    }
    public func runAnalysis(windowHours: Int, trigger: String, anchor: Date = Date(), timeout: TimeInterval = Defaults.analysisTimeout) async -> AnalysisOutcome {
        await run(Self.analysisPrompt(windowHours: windowHours, trigger: trigger, tool: tool, anchor: anchor), timeout: timeout)
    }

    /// The hourly analyzer alone, no LLM review: pulls the logs and writes one record per hour.
    public func fetchLogs(windowHours: Int, trigger: String, anchor: Date) async -> AnalysisOutcome {
        let (start, end) = Self.frozenSpan(windowHours: windowHours, anchor: anchor)
        let r = await runner.run("python3", [Self.hourlyScript, "--start", start, "--end", end, "--trigger", trigger],
                                 stdin: nil, cwd: serverRepoPath, timeout: Defaults.analysisTimeout)
        return AnalysisOutcome(ok: r.ok, exitCode: r.exitCode, timedOut: r.timedOut,
                               resultText: r.ok ? r.stdout : r.stderr, sessionId: nil)
    }

    public func runDailySummary(day: String, start: Date, end: Date) async -> AnalysisOutcome {
        await run(Self.dailyPrompt(day: day, start: start, end: end, tool: tool), timeout: Defaults.dailySummaryTimeout)
    }

    private func run(_ prompt: String, timeout: TimeInterval) async -> AnalysisOutcome {
        switch tool {
        case .claudeCode:
            return await runClaude(prompt, timeout: timeout)
        case .codex:
            return await runCodex(prompt, timeout: timeout)
        }
    }

    private func runClaude(_ prompt: String, timeout: TimeInterval) async -> AnalysisOutcome {
        let r = await runner.run("claude", Self.claudeArgs, stdin: prompt, cwd: serverRepoPath, timeout: timeout)
        guard r.ok else {
            return AnalysisOutcome(ok: false, exitCode: r.exitCode, timedOut: r.timedOut, resultText: r.stderr, sessionId: nil)
        }
        struct Env: Decodable { let result: String?; let session_id: String?; let is_error: Bool? }
        if let env = try? JSONDecoder().decode(Env.self, from: Data(r.stdout.utf8)) {
            let ok = env.is_error != true
            return AnalysisOutcome(ok: ok, exitCode: r.exitCode, timedOut: false,
                                   resultText: env.result ?? "", sessionId: env.session_id)
        }
        return AnalysisOutcome(ok: true, exitCode: 0, timedOut: false, resultText: r.stdout, sessionId: nil)
    }

    private func runCodex(_ prompt: String, timeout: TimeInterval) async -> AnalysisOutcome {
        let r = await runner.run("codex", Self.codexArgs(serverRepoPath: serverRepoPath), stdin: prompt, cwd: serverRepoPath, timeout: timeout)
        guard r.ok else {
            let text = r.stderr.isEmpty ? r.stdout : r.stderr
            return AnalysisOutcome(ok: false, exitCode: r.exitCode, timedOut: r.timedOut, resultText: text, sessionId: nil)
        }
        return AnalysisOutcome(ok: true, exitCode: r.exitCode, timedOut: false, resultText: r.stdout, sessionId: nil)
    }
}

public typealias ClaudeJob = AnalysisJob
