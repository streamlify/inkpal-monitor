import Foundation
public enum Defaults {
    public static let serverRepoPath = ("~/Documents/Develop/OpenAI/writer/server" as NSString).expandingTildeInPath
    public static let analysisTool = AnalysisTool.codex
    public static let monitorIntervalHours = 1
    public static let analysisTimeout: TimeInterval = 600   // 10 min hard cap per claude -p run
    /// The only account with log-view access to powerful-vertex-383101; the active gcloud account
    /// can silently be a different login (FatSecret work), so every gcloud call must pin it.
    public static let gcloudAccount = "webmeldev@gmail.com"
}
