import XCTest
@testable import MonitorCore

final class ThresholdEvaluatorTests: XCTestCase {
    private let threshold = AlertThreshold(errorCount: 20, slowStreamPerHour: 10)

    private func record(id: String = "2026-06-17T1200", status: String = "ok",
                        errors: [Int] = [], slow: Int = 0, hours: Double = 1,
                        p95: Double? = nil, attention: [String] = []) -> [String: Any] {
        var latency: [String: Any] = ["slowStreamCount": slow]
        if let p95 { latency["p95s"] = p95 }
        return [
            "id": id, "status": status,
            "window": ["hours": hours],
            "errorCategories": errors.map { ["name": "cat", "count": $0] },
            "attentionItems": attention,
            "latency": latency,
        ]
    }

    func testOkRecordDoesNotTrip() {
        XCTAssertNil(ThresholdEvaluator.evaluate(record: record(errors: [3, 4]), threshold: threshold))
    }

    func testErrorCountTrips() {
        let a = ThresholdEvaluator.evaluate(record: record(errors: [12, 9]), threshold: threshold)
        XCTAssertNotNil(a)
        XCTAssertTrue(a!.body.contains("错误 21"))
    }

    func testAttentionStatusTrips() {
        // low errors, but skill flagged the hour → trips
        let a = ThresholdEvaluator.evaluate(record: record(status: "attention", errors: [1], attention: ["Provider 硬截断 5 起"]), threshold: threshold)
        XCTAssertNotNil(a)
        XCTAssertTrue(a!.body.contains("Provider 硬截断"))
    }

    func testSlowStreamRateTrips() {
        // ok status, few errors, but 12 slow in a 1h window ≥ 10/h → trips
        XCTAssertNotNil(ThresholdEvaluator.evaluate(record: record(slow: 12), threshold: threshold))
    }

    func testSlowStreamRateRespectsWindowHours() {
        // 12 slow over 2h = 6/h < 10/h → does not trip on slow alone
        XCTAssertNil(ThresholdEvaluator.evaluate(record: record(slow: 12, hours: 2), threshold: threshold))
    }

    func testWorstAlertPicksHighestError() throws {
        let a = record(id: "2026-06-17T1000", errors: [21])
        let b = record(id: "2026-06-17T1100", errors: [40])
        let jsons = try [a, b].map { try JSONSerialization.data(withJSONObject: $0) }
        let alert = ThresholdEvaluator.worstAlert(recordJSONs: jsons, threshold: threshold)
        XCTAssertNotNil(alert)
        XCTAssertTrue(alert!.body.contains("2026-06-17 1100"))   // the 40-error hour wins; id T→space
        XCTAssertTrue(alert!.body.contains("错误 40"))
    }

    func testWorstAlertNilWhenNoneTrip() throws {
        let jsons = try [record(errors: [1]), record(errors: [2])].map { try JSONSerialization.data(withJSONObject: $0) }
        XCTAssertNil(ThresholdEvaluator.worstAlert(recordJSONs: jsons, threshold: threshold))
    }

    func testSeverityFiltersWarningsFromErrorTotal() {
        // warning 80 excluded, error 2 + no-severity 3 (treated as error) = 5
        var r = record(status: "ok", errors: [])
        r["errorCategories"] = [
            ["name": "cat", "count": 80, "severity": "warning"],
            ["name": "cat", "count": 2, "severity": "error"],
            ["name": "cat", "count": 3],
        ]
        XCTAssertNil(ThresholdEvaluator.evaluate(record: r, threshold: AlertThreshold(errorCount: 10)))
        XCTAssertNotNil(ThresholdEvaluator.evaluate(record: r, threshold: AlertThreshold(errorCount: 5)))
    }
}
