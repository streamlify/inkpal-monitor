import XCTest
@testable import MonitorCore
final class PathsTests: XCTestCase {
    func testDataDirsUnderAppSupport() {
        XCTAssertTrue(Paths.dataDir.path.hasSuffix("Application Support/InkPalMonitor"))
        XCTAssertEqual(Paths.runsDir.lastPathComponent, "runs")
        XCTAssertEqual(Paths.watchDir.lastPathComponent, "watch-sessions")
    }
    func testDefaults() {
        XCTAssertEqual(Defaults.fireHour, 12)
        XCTAssertEqual(Defaults.fireMinute, 3)
        XCTAssertEqual(Defaults.checkpointOffsetsMinutes, [5, 10, 30, 60, 240])
    }
}
