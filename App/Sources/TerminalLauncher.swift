import Foundation
import MonitorCore

/// Opens Terminal.app running a one-shot claude analysis the user can watch live (manual runs only).
/// Writes a self-contained .command script and `open`s it — no AppleScript, so it needs no Automation permission.
/// The skill still writes runs/<id>.json, so the dashboard updates when it finishes.
enum TerminalLauncher {
    static func analyze(hours: Int, repoPath: String) {
        let tmp = FileManager.default.temporaryDirectory
        let promptFile = tmp.appendingPathComponent("inkpal-analyze-\(hours)h-prompt.txt")
        let scriptFile = tmp.appendingPathComponent("inkpal-analyze-\(hours)h.command")
        try? ClaudeJob.analysisPrompt(windowHours: hours, trigger: "manual").write(to: promptFile, atomically: true, encoding: .utf8)

        // gcloud SSL env (single source of truth) + the same PATH dirs ProcessCommandRunner injects (a #!/bin/zsh
        // script doesn't source ~/.zshrc, so claude/gcloud must be put on PATH explicitly)
        let envExports = ProcessCommandRunner.gcloudEnv.map { "export \($0)='\($1)'" }.joined(separator: "\n")
        let script = """
        #!/bin/zsh
        export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/google-cloud-sdk/bin:$PATH"
        \(envExports)
        clear
        echo "=== InkPal Monitor: manual analysis (\(hours)h) - the dashboard updates when this finishes ==="
        echo
        cd '\(repoPath)'
        claude -p --permission-mode acceptEdits --allowedTools Bash Read Write Edit < '\(promptFile.path)'
        echo
        echo "=== done - refresh the dashboard. press Return to close this window ==="
        read
        """
        try? script.write(to: scriptFile, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Terminal", scriptFile.path]
        try? p.run()
    }
}
