import XCTest
@testable import MonitorCore
final class SmokeTests: XCTestCase {
    func testSmoke() { XCTAssertEqual(MonitorCore.version, "0.1.0") }
}
