import Foundation

public struct HTTPResponse: Sendable {
    public var status: Int
    public var body: Data
    public var ok: Bool { (200..<300).contains(status) }
    public init(status: Int, body: Data) { self.status = status; self.body = body }
}

public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

public struct URLSessionHTTPClient: HTTPClient {
    public init() {}
    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, resp) = try await URLSession.shared.data(for: request)
        return HTTPResponse(status: (resp as? HTTPURLResponse)?.statusCode ?? -1, body: data)
    }
}

/// Publishes RunRecords to Firebase Realtime Database and sends threshold alerts via FCM HTTP v1.
/// Auth reuses the machine's gcloud: a service account (activated once via
/// `gcloud auth activate-service-account`) mints a short-lived OAuth token that authorizes both the
/// RTDB REST writes and the FCM sends — so no service-account key handling or JWT signing lives here.
public struct RemotePublisher: Sendable {
    public struct Config: Sendable {
        public var databaseURL: String        // https://<proj>-default-rtdb.firebaseio.com (no trailing slash)
        public var projectId: String
        public var serviceAccountEmail: String
        public var dashboardURL: String        // Firebase Hosting URL the push deep-links to
        public init(databaseURL: String, projectId: String, serviceAccountEmail: String, dashboardURL: String = "") {
            self.databaseURL = databaseURL.hasSuffix("/") ? String(databaseURL.dropLast()) : databaseURL
            self.projectId = projectId
            self.serviceAccountEmail = serviceAccountEmail
            self.dashboardURL = dashboardURL
        }
        public var isConfigured: Bool { !databaseURL.isEmpty && !projectId.isEmpty && !serviceAccountEmail.isEmpty }
    }

    // One OAuth token carrying these scopes is accepted by both RTDB REST and FCM v1.
    static let scopes = [
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/firebase.database",
        "https://www.googleapis.com/auth/firebase.messaging",
    ].joined(separator: ",")

    let config: Config
    let runner: any CommandRunning
    let http: any HTTPClient

    public init(config: Config, runner: any CommandRunning, http: any HTTPClient = URLSessionHTTPClient()) {
        self.config = config; self.runner = runner; self.http = http
    }

    /// gcloud-minted OAuth access token for the configured service account, or nil if unavailable
    /// (e.g. the SA hasn't been activated) — callers no-op on nil.
    func accessToken() async -> String? {
        let r = await runner.run("gcloud",
            ["auth", "print-access-token", "--account=\(config.serviceAccountEmail)", "--scopes=\(Self.scopes)"],
            stdin: nil, cwd: nil, timeout: 30)
        guard r.ok else { return nil }
        let t = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// PUT one record to /<path>/<id>. `print=silent` makes RTDB return 204 instead of echoing the body.
    @discardableResult
    func putRecord(id: String, json: Data, token: String, path: String = "runs") async -> Bool {
        guard let url = URL(string: "\(config.databaseURL)/\(path)/\(id).json?access_token=\(token)&print=silent") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = json
        return ((try? await http.send(req))?.ok) ?? false
    }

    /// FCM registration tokens the web clients wrote to /pushTokens.
    func pushTokens(token: String) async -> [String] {
        guard let url = URL(string: "\(config.databaseURL)/pushTokens.json?access_token=\(token)") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        guard let resp = try? await http.send(req), resp.ok,
              let obj = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any] else { return [] }
        return Array(obj.keys)
    }

    /// Send one alert to one registration token via FCM HTTP v1.
    @discardableResult
    func sendPush(_ alert: Alert, to registrationToken: String, oauth: String) async -> Bool {
        guard let url = URL(string: "https://fcm.googleapis.com/v1/projects/\(config.projectId)/messages:send") else { return false }
        var message: [String: Any] = [
            "token": registrationToken,
            "notification": ["title": alert.title, "body": alert.body],
        ]
        if !config.dashboardURL.isEmpty {
            message["webpush"] = ["fcm_options": ["link": config.dashboardURL]]
        }
        guard let body = try? JSONSerialization.data(withJSONObject: ["message": message]) else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(oauth)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return ((try? await http.send(req))?.ok) ?? false
    }

    /// Post-run flow: publish every fresh record to RTDB, then (if any record trips the threshold)
    /// push one summary alert to all registered devices. Best-effort — returns silently on any
    /// missing prerequisite (unconfigured, no token) so it never blocks the local analysis flow.
    public func sync(recordJSONs: [Data], threshold: AlertThreshold) async {
        guard config.isConfigured, !recordJSONs.isEmpty, let token = await accessToken() else { return }
        for json in recordJSONs {
            guard let id = (try? JSONSerialization.jsonObject(with: json) as? [String: Any])?["id"] as? String else { continue }
            // /index is what the dashboard's first paint reads. Write it only after the record it
            // projects landed, so the index never lists a run whose detail fetch would 404 — and
            // never advertises counts newer than the detail behind them.
            guard await putRecord(id: id, json: json, token: token) else { continue }
            if let index = RunStore.indexRecord(from: json) {
                await putRecord(id: id, json: index, token: token, path: "index")
            }
        }
        guard let alert = ThresholdEvaluator.worstAlert(recordJSONs: recordJSONs, threshold: threshold) else { return }
        for device in await pushTokens(token: token) { await sendPush(alert, to: device, oauth: token) }
    }

    /// Publish one daily summary to /daily/<day> and push its headline. Best-effort like `sync`;
    /// no push when the write fails, so a notification never points at a summary that isn't there.
    public func publishDaily(day: String, json: Data, headline: String) async {
        guard config.isConfigured, let token = await accessToken(),
              await putRecord(id: day, json: json, token: token, path: "daily") else { return }
        let alert = Alert(title: "InkPal Monitor 日报 \(day)", body: headline)
        for device in await pushTokens(token: token) { await sendPush(alert, to: device, oauth: token) }
    }
}
