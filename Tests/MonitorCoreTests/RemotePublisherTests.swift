import XCTest
@testable import MonitorCore

final class RemotePublisherTests: XCTestCase {
    private let config = RemotePublisher.Config(
        databaseURL: "https://db.example.com/",   // trailing slash trimmed by Config
        projectId: "proj-1",
        serviceAccountEmail: "sa@proj-1.iam.gserviceaccount.com",
        dashboardURL: "https://dash.example.com")

    private func publisher(_ runner: MockCommandRunner, _ http: MockHTTPClient) -> RemotePublisher {
        RemotePublisher(config: config, runner: runner, http: http)
    }

    func testConfigTrimsTrailingSlash() {
        XCTAssertEqual(config.databaseURL, "https://db.example.com")
        XCTAssertTrue(config.isConfigured)
    }

    func testAccessTokenFromGcloud() async {
        let runner = MockCommandRunner(stdout: "ya29.tok\n")
        let token = await publisher(runner, MockHTTPClient()).accessToken()
        XCTAssertEqual(token, "ya29.tok")
        let call = runner.calls[0]
        XCTAssertEqual(call.exe, "gcloud")
        XCTAssertEqual(Array(call.args.prefix(2)), ["auth", "print-access-token"])
        XCTAssertTrue(call.args.contains("--account=sa@proj-1.iam.gserviceaccount.com"))
        XCTAssertTrue(call.args.contains { $0.hasPrefix("--scopes=") && $0.contains("firebase.messaging") && $0.contains("firebase.database") })
    }

    func testAccessTokenNilOnFailure() async {
        let runner = MockCommandRunner([CommandResult(exitCode: 1, stdout: "", stderr: "not activated", timedOut: false)])
        let token = await publisher(runner, MockHTTPClient()).accessToken()
        XCTAssertNil(token)
    }

    func testPutRecordURLAndBody() async {
        let http = MockHTTPClient([HTTPResponse(status: 204, body: Data())])
        let json = Data(#"{"id":"2026-06-17T1200"}"#.utf8)
        let ok = await publisher(MockCommandRunner(stdout: "t"), http).putRecord(id: "2026-06-17T1200", json: json, token: "TOK")
        XCTAssertTrue(ok)
        let req = http.requests[0]
        XCTAssertEqual(req.httpMethod, "PUT")
        XCTAssertEqual(req.url?.absoluteString, "https://db.example.com/runs/2026-06-17T1200.json?access_token=TOK&print=silent")
        XCTAssertEqual(req.httpBody, json)
    }

    func testPushTokensParsesKeys() async {
        let http = MockHTTPClient([HTTPResponse(status: 200, body: Data(#"{"devA":true,"devB":true}"#.utf8))])
        let tokens = await publisher(MockCommandRunner(stdout: "t"), http).pushTokens(token: "TOK")
        XCTAssertEqual(Set(tokens), ["devA", "devB"])
        XCTAssertEqual(http.requests[0].url?.absoluteString, "https://db.example.com/pushTokens.json?access_token=TOK")
    }

    func testPushTokensEmptyWhenNull() async {
        let http = MockHTTPClient([HTTPResponse(status: 200, body: Data("null".utf8))])
        let tokens = await publisher(MockCommandRunner(stdout: "t"), http).pushTokens(token: "TOK")
        XCTAssertTrue(tokens.isEmpty)
    }

    func testSendPushPayload() async throws {
        let http = MockHTTPClient([HTTPResponse(status: 200, body: Data())])
        let alert = Alert(title: "T!", body: "boom")
        let ok = await publisher(MockCommandRunner(stdout: "t"), http).sendPush(alert, to: "dev-1", oauth: "OAUTH")
        XCTAssertTrue(ok)
        let req = http.requests[0]
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url?.absoluteString, "https://fcm.googleapis.com/v1/projects/proj-1/messages:send")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer OAUTH")
        let msg = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody ?? Data()) as? [String: Any])
        let message = try XCTUnwrap(msg["message"] as? [String: Any])
        XCTAssertEqual(message["token"] as? String, "dev-1")
        let notification = try XCTUnwrap(message["notification"] as? [String: Any])
        XCTAssertEqual(notification["title"] as? String, "T!")
        XCTAssertEqual(notification["body"] as? String, "boom")
        let webpush = try XCTUnwrap(message["webpush"] as? [String: Any])
        XCTAssertEqual((webpush["fcm_options"] as? [String: Any])?["link"] as? String, "https://dash.example.com")
    }

    // full post-run orchestration: publish records, then push one alert to each device
    func testSyncPublishesThenPushes() async {
        let runner = MockCommandRunner(stdout: "TOK")   // accessToken()
        let http = MockHTTPClient([
            HTTPResponse(status: 204, body: Data()),                                   // PUT /runs record
            HTTPResponse(status: 204, body: Data()),                                   // PUT /index projection
            HTTPResponse(status: 200, body: Data(#"{"dev-1":true}"#.utf8)),            // GET pushTokens
            HTTPResponse(status: 200, body: Data()),                                   // POST fcm
        ])
        let tripping = Data(#"{"id":"2026-06-17T1200","status":"attention","window":{"hours":1},"errorCategories":[{"name":"c","count":30}],"attentionItems":[]}"#.utf8)
        await publisher(runner, http).sync(recordJSONs: [tripping], threshold: AlertThreshold(errorCount: 20))
        let urls = http.requests.map { $0.url?.absoluteString ?? "" }
        XCTAssertTrue(urls.contains { $0.hasPrefix("https://db.example.com/runs/2026-06-17T1200.json") })
        XCTAssertTrue(urls.contains("https://db.example.com/pushTokens.json?access_token=TOK"))
        XCTAssertTrue(urls.contains("https://fcm.googleapis.com/v1/projects/proj-1/messages:send"))
        // the index must follow the record it projects, never precede it — otherwise the dashboard
        // can list a run whose detail fetch 404s
        let runsAt = urls.firstIndex { $0.hasPrefix("https://db.example.com/runs/2026-06-17T1200.json") }
        let indexAt = urls.firstIndex { $0.hasPrefix("https://db.example.com/index/2026-06-17T1200.json") }
        XCTAssertNotNil(indexAt)
        XCTAssertLessThan(try XCTUnwrap(runsAt), try XCTUnwrap(indexAt))
    }

    // the projection is written from the same bytes, so /index mirrors /runs field-for-field
    func testSyncWritesProjectedIndexBody() async throws {
        let runner = MockCommandRunner(stdout: "TOK")
        let http = MockHTTPClient([HTTPResponse(status: 204, body: Data()), HTTPResponse(status: 204, body: Data())])
        let rec = Data(#"{"id":"2026-06-17T1200","status":"ok","window":{"hours":1},"errorCategories":[{"key":"empty","name":"c","count":2,"severity":"warning","userImpact":"none"}],"attentionItems":["x"],"comparisonNote":"n","extract":{"accepted":3}}"#.utf8)
        await publisher(runner, http).sync(recordJSONs: [rec], threshold: AlertThreshold(errorCount: 99))
        let req = try XCTUnwrap(http.requests.first { $0.url?.absoluteString.contains("/index/") == true })
        let body = try JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as! [String: Any]
        XCTAssertEqual(body["attnCount"] as? Int, 1)
        XCTAssertNil(body["extract"]); XCTAssertNil(body["comparisonNote"]); XCTAssertNil(body["attentionItems"])
        let cat = (body["errorCategories"] as! [[String: Any]])[0]
        XCTAssertEqual(cat["count"] as? Int, 2)
        XCTAssertNil(cat["userImpact"])
    }

    func testSyncSkipsPushWhenNoTrip() async {
        let runner = MockCommandRunner(stdout: "TOK")
        let http = MockHTTPClient([HTTPResponse(status: 204, body: Data()), HTTPResponse(status: 204, body: Data())])
        let clean = Data(#"{"id":"2026-06-17T1200","status":"ok","window":{"hours":1},"errorCategories":[{"name":"c","count":2}]}"#.utf8)
        await publisher(runner, http).sync(recordJSONs: [clean], threshold: AlertThreshold(errorCount: 20))
        let urls = http.requests.map { $0.url?.absoluteString ?? "" }
        XCTAssertTrue(urls.contains { $0.hasPrefix("https://db.example.com/runs/") })    // published
        XCTAssertFalse(urls.contains { $0.contains("fcm.googleapis.com") })              // no push
    }

    func testSyncNoopsWhenUnconfigured() async {
        let bare = RemotePublisher.Config(databaseURL: "", projectId: "", serviceAccountEmail: "")
        let http = MockHTTPClient()
        let runner = MockCommandRunner(stdout: "TOK")
        await RemotePublisher(config: bare, runner: runner, http: http).sync(recordJSONs: [Data("{}".utf8)], threshold: AlertThreshold(errorCount: 1))
        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertTrue(runner.calls.isEmpty)   // never even mints a token
    }

    func testPublishDailyWritesItThenPushesTheHeadline() async throws {
        let runner = MockCommandRunner(stdout: "TOK")
        let http = MockHTTPClient([
            HTTPResponse(status: 204, body: Data()),                                   // PUT /daily
            HTTPResponse(status: 200, body: Data(#"{"dev-1":true}"#.utf8)),            // GET pushTokens
            HTTPResponse(status: 200, body: Data()),                                   // POST fcm
        ])
        let json = Data(#"{"date":"2026-06-16","headline":"空响应集中在 DeepSeek"}"#.utf8)
        await publisher(runner, http).publishDaily(day: "2026-06-16", json: json, headline: "空响应集中在 DeepSeek")
        XCTAssertEqual(http.requests[0].url?.absoluteString, "https://db.example.com/daily/2026-06-16.json?access_token=TOK&print=silent")
        XCTAssertEqual(http.requests[0].httpBody, json)
        let push = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(http.requests[2].httpBody)) as? [String: Any])
        let note = try XCTUnwrap((push["message"] as? [String: Any])?["notification"] as? [String: String])
        XCTAssertEqual(note["title"], "InkPal Monitor 日报 2026-06-16")
        XCTAssertEqual(note["body"], "空响应集中在 DeepSeek")
    }

    func testPublishDailySkipsThePushWhenTheWriteFails() async {
        let http = MockHTTPClient([HTTPResponse(status: 401, body: Data())])
        await publisher(MockCommandRunner(stdout: "TOK"), http).publishDaily(day: "2026-06-16", json: Data("{}".utf8), headline: "h")
        XCTAssertEqual(http.requests.count, 1)
    }
}
