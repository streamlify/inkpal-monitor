import Foundation
public enum Defaults {
    public static let fireHour = 12
    public static let fireMinute = 3
    public static let checkpointOffsetsMinutes = [5, 10, 30, 60, 240]   // +5m/+10m/+30m/+1h/+4h
    public static let serverRepoPath = ("~/Documents/Develop/OpenAI/writer/server" as NSString).expandingTildeInPath
    public static let analysisTimeout: TimeInterval = 600   // 10 min hard cap per claude -p run
    public static let gcloudRegion = "us-central1"
    public static let gcloudService = "inkpal-oct20"
    public static let gcloudProject = "powerful-vertex-383101"
}
