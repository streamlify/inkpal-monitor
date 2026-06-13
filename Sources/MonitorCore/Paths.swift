import Foundation
public enum MonitorCore { public static let version = "0.1.0" }
public enum Paths {
    public static var dataDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("InkPalMonitor", isDirectory: true)
    }
    public static var runsDir: URL { dataDir.appendingPathComponent("runs", isDirectory: true) }
    public static var watchDir: URL { dataDir.appendingPathComponent("watch-sessions", isDirectory: true) }
    public static func ensureDirs() {
        for d in [runsDir, watchDir] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }
}
