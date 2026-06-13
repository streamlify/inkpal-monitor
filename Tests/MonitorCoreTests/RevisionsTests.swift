import XCTest
@testable import MonitorCore

final class RevisionsTests: XCTestCase {
    func testParsesGcloudJSON() async {
        let json = """
        [{"metadata":{"name":"inkpal-oct20-00520-k9r","creationTimestamp":"2026-06-12T22:56:00Z"}},
         {"metadata":{"name":"inkpal-oct20-00518-wvq","creationTimestamp":"2026-06-11T16:30:00Z"}}]
        """
        let mock = MockCommandRunner(stdout: json)
        let revs = await Revisions.fetch(runner: mock, limit: 5)
        XCTAssertEqual(revs.count, 2)
        XCTAssertEqual(revs[0].name, "inkpal-oct20-00520-k9r")
        XCTAssertNotNil(revs[0].deployedAt)
        let args = mock.calls[0].args.joined(separator: " ")
        XCTAssertTrue(args.contains("run") && args.contains("revisions") && args.contains("--region"))
    }
    func testFetchFailureGivesEmpty() async {
        let mock = MockCommandRunner([CommandResult(exitCode: 1, stdout: "", stderr: "auth", timedOut: false)])
        let revs = await Revisions.fetch(runner: mock, limit: 5)
        XCTAssertTrue(revs.isEmpty)
    }
    func testParsesFractionalSecondsTimestamp() async {
        // KRM timestamps are usually whole-second, but a fractional-second value must still parse (not fall back to nil)
        let json = """
        [{"metadata":{"name":"inkpal-oct20-00600-aaa","creationTimestamp":"2026-06-12T22:56:00.123456Z"}}]
        """
        let revs = await Revisions.fetch(runner: MockCommandRunner(stdout: json), limit: 5)
        XCTAssertEqual(revs.count, 1)
        XCTAssertNotNil(revs[0].deployedAt)
    }
}
