import XCTest
@testable import MonitorCore
final class PathsTests: XCTestCase {
    func testDataDirsUnderAppSupport() {
        XCTAssertTrue(Paths.dataDir.path.hasSuffix("Application Support/InkPalMonitor"))
        XCTAssertEqual(Paths.runsDir.lastPathComponent, "runs")
    }
    func testDefaults() {
        XCTAssertTrue(Defaults.serverRepoPath.hasSuffix("/writer/server"))
        XCTAssertEqual(Defaults.monitorIntervalHours, 1)
        XCTAssertEqual(Defaults.analysisTimeout, 600)
    }
}
