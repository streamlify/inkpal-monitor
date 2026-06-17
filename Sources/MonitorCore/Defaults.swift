import Foundation
public enum Defaults {
    public static let serverRepoPath = ("~/Documents/Develop/OpenAI/writer/server" as NSString).expandingTildeInPath
    public static let analysisTimeout: TimeInterval = 600   // 10 min hard cap per claude -p run
}
