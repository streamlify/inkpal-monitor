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

    static let args = ["-p", "--output-format", "json", "--permission-mode", "acceptEdits",
                       "--allowedTools", "Bash", "Read", "Write", "Edit"]

    /// The analysis prompt — shared by the headless run and the Terminal-visible run (TerminalLauncher).
    public static func analysisPrompt(windowHours: Int, trigger: String) -> String {
        """
        运行 inkpal-error-analysis skill：分析最近 \(windowHours) 小时（trigger=\(trigger)），\
        照常做分类/延迟/fixer/GA4 分析，并务必按 SKILL.md「结构化输出」节把结果写入 \
        ~/Library/Application Support/InkPalMonitor/runs/<id>.json（id=本地时间戳 YYYY-MM-DDTHHmm，精确到分钟）。\
        gcloud/bq 按 SKILL.md 的 NO_PROXY 约定调用。
        """
    }
    public func runAnalysis(windowHours: Int, trigger: String, timeout: TimeInterval = Defaults.analysisTimeout) async -> ClaudeOutcome {
        return await runClaude(Self.analysisPrompt(windowHours: windowHours, trigger: trigger), timeout: timeout)
    }

    public func runDeployWatch(revision: String, deployedAt: Date, offsetLabel: String,
                               isFirst: Bool, isFinal: Bool, scheduleLabels: [String],
                               sessionFile: String, timeout: TimeInterval = Defaults.analysisTimeout) async -> ClaudeOutcome {
        let dep = ISO8601DateFormatter().string(from: deployedAt)
        let firstNote = isFirst
            ? "这是起始检查点：先用只读 git log/show 读该 revision 的发布日志与 diff，产出 deployContext+watchFocus，并新建含 status=watching、revision、deployedAt、schedule=\(scheduleLabels)、startedAt 的 WatchSession 骨架。"
            : "WatchSession 文件已存在，读出后追加本检查点。"
        let finalNote = isFinal ? "这是最后一个检查点：追加本检查点后再写 finalVerdict（对照本次改动判断部署是否健康），并按 finalVerdict 把顶层 status 置为 ended（健康）或 attention（有命中）。" : ""
        let prompt = """
        运行 inkpal-error-analysis 的 deploy-watch 模式：观察对象 revision=\(revision)，\
        部署时刻 deployedAt=\(dep)，当前检查点 offset=\(offsetLabel)，完整检查点计划=\(scheduleLabels)。\
        分析从部署时刻到现在该 revision 的日志，对照基线与 watchFocus，把本检查点结果追加进 WatchSession 文件：\(sessionFile)。\
        \(firstNote)\(finalNote)\
        严格按 SKILL.md「deploy-watch 模式」节与 spec §4 的 WatchSession schema（字段名/枚举不得自创）。
        """
        return await runClaude(prompt, timeout: timeout)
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
