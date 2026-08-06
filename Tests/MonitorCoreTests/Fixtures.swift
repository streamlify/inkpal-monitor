import Foundation
@testable import MonitorCore

final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var responses: [HTTPResponse]
    init(_ responses: [HTTPResponse] = []) { self.responses = responses }
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        lock.withLock {
            requests.append(request)
            return responses.isEmpty ? HTTPResponse(status: 200, body: Data()) : responses.removeFirst()
        }
    }
}

final class MockCommandRunner: CommandRunning, @unchecked Sendable {
    struct Call { let exe: String; let args: [String]; let stdin: String?; let cwd: String? }
    private let lock = NSLock()
    private(set) var calls: [Call] = []
    var results: [CommandResult]
    var delayNanos: UInt64 = 0
    init(_ results: [CommandResult]) { self.results = results }
    convenience init(stdout: String) { self.init([CommandResult(exitCode: 0, stdout: stdout, stderr: "", timedOut: false)]) }
    func run(_ exe: String, _ args: [String], stdin: String?, cwd: String?, timeout: TimeInterval?) async -> CommandResult {
        if delayNanos > 0 { try? await Task.sleep(nanoseconds: delayNanos) }
        return lock.withLock {
            calls.append(Call(exe: exe, args: args, stdin: stdin, cwd: cwd))
            return results.isEmpty ? CommandResult(exitCode: 1, stdout: "", stderr: "mock exhausted", timedOut: false)
                                   : results.removeFirst()
        }
    }
}
