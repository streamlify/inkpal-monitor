import Foundation

public struct CommandResult: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
    public var ok: Bool { exitCode == 0 && !timedOut }
}

public protocol CommandRunning: Sendable {
    func run(_ executable: String, _ args: [String], stdin: String?, cwd: String?, timeout: TimeInterval?) async -> CommandResult
}

public struct ProcessCommandRunner: CommandRunning {
    public static let gcloudEnv = [
        "NO_PROXY": "googleapis.com,.googleapis.com",
        "CLOUDSDK_CORE_CUSTOM_CA_CERTS_FILE": "/etc/ssl/cert.pem",
    ]
    public var extraEnv: [String: String]
    public var registry: ProcessRegistry?
    public init(extraEnv: [String: String] = [:], registry: ProcessRegistry? = nil) { self.extraEnv = extraEnv; self.registry = registry }

    public func run(_ executable: String, _ args: [String], stdin: String?, cwd: String?, timeout: TimeInterval?) async -> CommandResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = [executable] + args
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        let path = env["PATH"] ?? "/usr/bin:/bin"
        for extra in ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/google-cloud-sdk/bin"]
        where !path.contains(extra) { env["PATH"] = (env["PATH"] ?? path) + ":" + extra }
        extraEnv.forEach { env[$0] = $1 }
        proc.environment = env
        if let cwd { proc.currentDirectoryURL = URL(fileURLWithPath: cwd) }

        let outPipe = Pipe(), errPipe = Pipe()
        proc.standardOutput = outPipe; proc.standardError = errPipe
        let inPipe: Pipe? = stdin != nil ? Pipe() : nil
        if let inPipe { proc.standardInput = inPipe }

        let rp = RunningProcess(proc)   // installs terminationHandler BEFORE run()
        do { try proc.run() } catch {
            return CommandResult(exitCode: -1, stdout: "", stderr: "\(error)", timedOut: false)
        }
        let pid = proc.processIdentifier
        registry?.register(pid)
        // start draining AFTER run() succeeds; must start before awaiting exit (full pipe buffer would deadlock the child)
        async let outData = readAll(outPipe)
        async let errData = readAll(errPipe)
        if let stdin, let inPipe {
            let fh = inPipe.fileHandleForWriting
            DispatchQueue.global().async { fh.write(Data(stdin.utf8)); try? fh.close() }
        }
        let killer = timeout.map { t in Task { try? await Task.sleep(nanoseconds: UInt64(t * 1_000_000_000)); rp.timeoutTerminate() } }
        let code = await rp.waitForExit()
        registry?.unregister(pid)
        killer?.cancel()
        let (out, err) = await (outData, errData)
        return CommandResult(exitCode: code, stdout: String(decoding: out, as: UTF8.self),
                             stderr: String(decoding: err, as: UTF8.self), timedOut: rp.didTimeout)
    }
    private func readAll(_ pipe: Pipe) async -> Data {
        await withCheckedContinuation { c in
            DispatchQueue.global().async { c.resume(returning: pipe.fileHandleForReading.readDataToEndOfFile()) }
        }
    }
}

/// Lock-guarded wrapper: one async exit result + records timeout-kill. terminationHandler is set in init (before run()).
private final class RunningProcess: @unchecked Sendable {
    private let proc: Process
    private let lock = NSLock()
    private var status: Int32?
    private var waiter: CheckedContinuation<Int32, Never>?
    private var killedByTimeout = false
    init(_ p: Process) {
        proc = p
        proc.terminationHandler = { [weak self] pr in
            guard let self else { return }
            lock.lock()
            if status == nil { status = pr.terminationStatus }
            let w = waiter; waiter = nil; let s = status!
            lock.unlock()
            w?.resume(returning: s)
        }
    }
    func waitForExit() async -> Int32 {
        await withCheckedContinuation { cont in
            lock.lock()
            if let s = status { lock.unlock(); cont.resume(returning: s); return }
            waiter = cont; lock.unlock()
        }
    }
    func timeoutTerminate() {
        lock.lock()
        guard status == nil, proc.isRunning else { lock.unlock(); return }
        killedByTimeout = true
        lock.unlock()
        proc.terminate()
    }
    var didTimeout: Bool { lock.lock(); defer { lock.unlock() }; return killedByTimeout }
}
