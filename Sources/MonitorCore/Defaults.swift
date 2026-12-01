import Foundation
public enum Defaults {
    public static let serverRepoPath = ("~/Documents/Develop/OpenAI/writer/server" as NSString).expandingTildeInPath
    public static let analysisTool = AnalysisTool.codex
    public static let codexModel = "gpt-6.2-sol"
    public static let codexReasoningEffort = "medium"
    public static let monitorIntervalHours = 1
    public static let analysisTimeout: TimeInterval = 600   // 10 min hard cap per claude -p run
    public static let dailySummaryTimeout: TimeInterval = 1200   // reads a day plus a 7-day baseline of records
    /// The only account with log-view access to powerful-vertex-383101; the active gcloud account
    /// can silently be a different login (FatSecret work), so every gcloud call must pin it.
    public static let gcloudAccount = "webmeldev@gmail.com"

    // Cloud sync + push (empty = disabled until configured in Settings). See RemotePublisher.
    public static let databaseURL = ""            // https://<proj>-default-rtdb.firebaseio.com
    public static let firebaseProjectId = ""      // Firebase/GCP project id (for FCM v1)
    public static let serviceAccountEmail = ""    // SA activated via `gcloud auth activate-service-account`
    public static let dashboardURL = ""           // Firebase Hosting URL, deep-linked from the push
    public static let errorThreshold = 20         // total errors in a record that trips a push
}
