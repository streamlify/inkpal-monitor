import Foundation
import Network

/// Minimal loopback-only HTTP/1.1 server built on Network.framework (no third-party deps).
/// Serves the static `web/` directory plus two dynamic JSON endpoints backed by `RunStore`.
public final class APIServer: @unchecked Sendable {
    private let webRoot: URL
    private let runsDir: URL
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "apiserver")
    /// Only ever touched from `queue`, which is serial — same discipline as `listener`.
    private var indexCache: (stamp: String, body: Data)?
    public init(webRoot: URL, runsDir: URL) {
        self.webRoot = webRoot; self.runsDir = runsDir
    }

    /// Bind 127.0.0.1 on the first free port in 8765...8800 and start accepting connections.
    /// Returns the chosen port, or throws if no port in the range is available.
    @discardableResult
    public func start() throws -> UInt16 {
        for p in UInt16(8765)...8800 {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: p)!)
            guard let l = try? NWListener(using: params) else { continue }
            let box = ReadyBox()
            l.stateUpdateHandler = { st in
                switch st { case .ready: box.signal(true); case .failed, .cancelled: box.signal(false); default: break }
            }
            l.newConnectionHandler = { [weak self] c in self?.handle(c) }
            l.start(queue: queue)
            if box.wait(2), box.ready { listener = l; return p }
            l.cancel()
        }
        throw NSError(domain: "APIServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "no free port"])
    }
    public func stop() { listener?.cancel(); listener = nil }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveRequest(conn, accumulated: Data())
    }

    /// Accumulate bytes until the full request header (\r\n\r\n) arrives — TCP may fragment it.
    private func receiveRequest(_ conn: NWConnection, accumulated: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, _ in
            guard let self else { conn.cancel(); return }
            var buf = accumulated
            if let data { buf.append(data) }
            let headerEnd = buf.range(of: Data("\r\n\r\n".utf8))
            if headerEnd == nil && !isComplete && buf.count < 65536 {
                self.receiveRequest(conn, accumulated: buf); return
            }
            let reqLine = String(decoding: buf, as: UTF8.self).split(separator: "\r\n").first ?? ""
            let parts = reqLine.split(separator: " ")
            let path = parts.count >= 2 ? String(parts[1]) : "/"
            let (status, mime, body) = self.route(path)
            let header = "HTTP/1.1 \(status)\r\nContent-Type: \(mime)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var out = Data(header.utf8); out.append(body)
            conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    /// Map a request path to (status line, content type, body). API routes win; otherwise serve
    /// a file under webRoot, blocking `..` traversal and 404ing missing files.
    private func route(_ rawPath: String) -> (String, String, Data) {
        let path = rawPath.split(separator: "?").first.map(String.init) ?? rawPath
        if path == "/api/runs.json" { return ("200 OK", "application/json", RunStore.aggregatedJSON(dir: runsDir)) }
        // mirrors the cloud contract (/index + /runs/<id>) so the page runs one code path against either
        if path == "/api/index.json" { return ("200 OK", "application/json", cachedIndex()) }
        if path.hasPrefix("/api/runs/"), path.hasSuffix(".json") {
            let id = String(path.dropFirst("/api/runs/".count).dropLast(".json".count))
            guard let body = RunStore.record(dir: runsDir, id: id) else {
                return ("404 Not Found", "text/plain", Data("not found".utf8))
            }
            return ("200 OK", "application/json", body)
        }
        let rel = path == "/" ? "index.html" : String(path.drop(while: { $0 == "/" }))
        guard !rel.contains("..") else { return ("403 Forbidden", "text/plain", Data("forbidden".utf8)) }
        let file = webRoot.appendingPathComponent(rel)
        guard let body = try? Data(contentsOf: file) else { return ("404 Not Found", "text/plain", Data("not found".utf8)) }
        return ("200 OK", Self.mime(file.pathExtension), body)
    }

    /// Rebuilt only when a record is written or the clock hour turns; every other request is a
    /// directory scan away from being served.
    private func cachedIndex() -> Data {
        let stamp = RunStore.indexStamp(dir: runsDir)
        if let c = indexCache, c.stamp == stamp { return c.body }
        let body = RunStore.indexJSON(dir: runsDir)
        indexCache = (stamp, body)
        return body
    }

    static func mime(_ ext: String) -> String {
        switch ext.lowercased() {
        case "html": "text/html; charset=utf-8"
        case "js": "text/javascript; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "json": "application/json"
        case "webmanifest": "application/manifest+json"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        default: "application/octet-stream"
        }
    }
}

/// Thread-safe one-shot signal used to wait for the listener to reach `.ready` synchronously.
private final class ReadyBox: @unchecked Sendable {
    private let sem = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value = false
    func signal(_ ok: Bool) { lock.lock(); value = ok; lock.unlock(); sem.signal() }
    func wait(_ seconds: Double) -> Bool { sem.wait(timeout: .now() + seconds) == .success }
    var ready: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
