import Foundation
public enum MonitorCore { public static let version = "0.1.0" }
public enum Paths {
    public static var dataDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("InkPalMonitor", isDirectory: true)
    }
    public static var runsDir: URL { dataDir.appendingPathComponent("runs", isDirectory: true) }
    /// Daily summaries live outside runs/, so the watermark, acceptance and index never see them.
    public static var dailyDir: URL { dataDir.appendingPathComponent("daily", isDirectory: true) }
    public static func ensureDirs() {
        try? FileManager.default.createDirectory(at: runsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dailyDir, withIntermediateDirectories: true)
    }
}
