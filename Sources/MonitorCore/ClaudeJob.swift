import Foundation

public struct ClaudeOutcome: Sendable {
    public var ok: Bool
    public var exitCode: Int32
    public var timedOut: Bool
    public var resultText: String
    public var sessionId: String?
}

public struct ClaudeJob: Sendable {
    let runner: any CommandRunning
    let serverRepoPath: String
    public init(runner: any CommandRunning, serverRepoPath: String) {
        self.runner = runner; self.serverRepoPath = serverRepoPath
    }

    // headless 分析固定用 sonnet（每小时定时跑，sonnet 足够且更快更省）
    static let args = ["-p", "--model", "sonnet", "--output-format", "json", "--permission-mode", "acceptEdits",
                       "--allowedTools", "Bash", "Read", "Write", "Edit"]

    /// The analysis prompt — shared by the headless run and the Terminal-visible run (TerminalLauncher).
    /// Scope is the hourly monitoring set: error classification + Slow Stream (with per-model slowLanes)
    /// + latency p95/p99. GA4/fixers are null. `trigger` selects the per-mode rules in SKILL.md.
    public static func analysisPrompt(windowHours: Int, trigger: String) -> String {
        let common = """
        运行 inkpal-error-analysis skill 分析最近 \(windowHours) 小时的生产日志（trigger=\(trigger)）：\
        按 SKILL.md 的定时范围做 error 分类 + Slow Stream（含 slowLanes 按模型分桶）+ 延迟分位 p95/p99，\
        GA4 与 fixers 置 null。务必按「结构化输出」节把结果写入 \
        ~/Library/Application Support/InkPalMonitor/runs/<id>.json。gcloud/bq 按 SKILL.md 的 NO_PROXY 约定调用。
        """
        // id 约定（全系统一致）：id = 被分析自然小时的【起点】整点本地时间戳 YYYY-MM-DDTHH00，
        // window.startUTC/endUTC = 该自然小时 [起点整点, 下一整点)。分析的是【已结束】的完整自然小时。
        switch trigger {
        case "catchup":
            return common + " 补抓模式：对最近 \(windowHours) 个**已结束的完整自然小时**，每个 [整点, 下一整点) 各写一份"
                + " RunRecord（window.hours=1、startUTC/endUTC 为该小时边界、id 为该小时**起点**整点 YYYY-MM-DDTHH00），"
                + "共 \(windowHours) 份，不写 Obsidian。"
        case "scheduled":
            return common + " 定时小时运行：分析【刚结束】的那个完整自然小时 [上一整点, 当前整点)，window.hours=1、"
                + "startUTC/endUTC 为该小时边界、id 为该小时**起点**整点 YYYY-MM-DDTHH00，只写一份 RunRecord，不写 Obsidian。"
        default:
            return common + " 手动运行：window.hours=\(windowHours)、id=当前时间戳，写 RunRecord（trigger=manual）。"
        }
    }
    public func runAnalysis(windowHours: Int, trigger: String, timeout: TimeInterval = Defaults.analysisTimeout) async -> ClaudeOutcome {
        return await runClaude(Self.analysisPrompt(windowHours: windowHours, trigger: trigger), timeout: timeout)
    }

    private func runClaude(_ prompt: String, timeout: TimeInterval) async -> ClaudeOutcome {
        let r = await runner.run("claude", Self.args, stdin: prompt, cwd: serverRepoPath, timeout: timeout)
        guard r.ok else {
            return ClaudeOutcome(ok: false, exitCode: r.exitCode, timedOut: r.timedOut, resultText: r.stderr, sessionId: nil)
        }
        struct Env: Decodable { let result: String?; let session_id: String?; let is_error: Bool? }
        if let env = try? JSONDecoder().decode(Env.self, from: Data(r.stdout.utf8)) {
            let ok = env.is_error != true
            return ClaudeOutcome(ok: ok, exitCode: r.exitCode, timedOut: false,
                                 resultText: env.result ?? "", sessionId: env.session_id)
        }
        return ClaudeOutcome(ok: true, exitCode: 0, timedOut: false, resultText: r.stdout, sessionId: nil)
    }
}
