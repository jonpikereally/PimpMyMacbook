import Foundation

/// Codex limits on a ChatGPT plan. Ported from Codex Usage: it asks the
/// installed Codex client, which uses its own sign-in, through the documented
/// `account/rateLimits/read` app-server method. This app holds no credentials.
///
/// The one thing this module does that others don't is start a program, so it
/// is fenced in:
/// - Only on the module's own queue, one at a time; the module never starts a
///   second check while one is running.
/// - A hard deadline: the client is asked to quit, then force-quit two seconds
///   later, so no Codex process is left behind.
/// - Plain POSIX reads and throwing writes. FileHandle.availableData raises an
///   Objective-C exception on a read error, which Swift can't catch and which
///   would take down every module. SIGPIPE is ignored app-wide (main.swift),
///   so a client that quits early gives an error, not a crash.
/// - `cancel()` (module turned off, app quitting) stops a running check.
struct CodexReading: Equatable {
    var session: UsageWindow?
    var weekly: UsageWindow?
    var at: Date
}

final class CodexUsageReader {
    static let candidates = [
        "/Applications/Codex.app/Contents/Resources/codex",
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/opt/homebrew/bin/codex",
        "/usr/local/bin/codex",
    ]

    static var binary: String? {
        let override = ProcessInfo.processInfo.environment["CODEX_BINARY"].map { [$0] } ?? []
        return (override + candidates).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isInstalled: Bool { binary != nil }

    private let lock = NSLock()
    private var running: Process?
    private let timeout: TimeInterval = 15
    /// A reply far bigger than this is not a rate-limit answer.
    private let maxReply = 1024 * 1024

    /// Call on the module's queue only. Blocks until Codex answers, fails, or the deadline.
    func read() throws -> CodexReading {
        guard let binary = Self.binary else { throw AppError(.codexNotFound) }
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["app-server", "--stdio"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw AppError(.codexFailed, "couldn't start: \(error.localizedDescription)") }
        setRunning(process)

        let timedOut = Flag()
        let deadline = DispatchWorkItem { [weak self] in
            timedOut.set()
            self?.stop(process)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer {
            deadline.cancel()
            try? input.fileHandleForWriting.close()
            stop(process)
            setRunning(nil)
            try? output.fileHandleForReading.close()
        }

        func send(_ message: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(10)
            do { try input.fileHandleForWriting.write(contentsOf: data) }
            catch { throw AppError(.codexFailed, "Codex closed the connection") }
        }

        try send(["id": 1, "method": "initialize",
                  "params": ["clientInfo": ["name": "pimpmymacbook", "version": AppVersion.version]]])
        let fd = output.fileHandleForReading.fileDescriptor
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let giveUp = Date().addingTimeInterval(timeout + 1)
        while true {
            // poll() first, so this never blocks past the deadline even if something
            // Codex started keeps the pipe open after Codex itself is gone.
            if timedOut.isSet || Date() > giveUp {
                throw AppError(.codexTimedOut, "no answer within \(Int(timeout)) s")
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 250)
            if ready < 0 && errno == EINTR { continue }
            if ready == 0 { continue }
            let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 {
                if timedOut.isSet { throw AppError(.codexTimedOut, "no answer within \(Int(timeout)) s") }
                throw AppError(.codexFailed, "Codex quit without answering")
            }
            buffer.append(contentsOf: chunk[0..<n])
            if buffer.count > maxReply { throw AppError(.codexMalformed, "reply too large") }
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
                guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let id = (json["id"] as? NSNumber)?.intValue else { continue }
                if let error = json["error"] as? [String: Any] {
                    throw AppError(.codexRefused, error["message"] as? String)
                }
                if id == 1 {
                    try send(["method": "initialized"])
                    try send(["id": 2, "method": "account/rateLimits/read"])
                } else if id == 2 {
                    return try Self.parse(json["result"])
                }
            }
        }
    }

    /// Stops a check in progress (module turned off, app quitting). Any thread.
    func cancel() {
        lock.lock(); let p = running; lock.unlock()
        if let p { stop(p) }
    }

    private func setRunning(_ p: Process?) {
        lock.lock(); running = p; lock.unlock()
    }

    /// Ask nicely, then force-quit if it's still there two seconds later.
    private func stop(_ p: Process) {
        guard p.isRunning else { return }
        p.terminate()
        let pid = p.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            if p.isRunning && pid > 0 { kill(pid, SIGKILL) }
        }
    }

    static func parse(_ result: Any?) throws -> CodexReading {
        guard let r = result as? [String: Any] else { throw AppError(.codexMalformed, "no result") }
        let byId = r["rateLimitsByLimitId"] as? [String: Any]
        guard let limits = (byId?["codex"] ?? r["rateLimits"]) as? [String: Any] else {
            throw AppError(.codexMalformed, "no rate limits in the reply")
        }
        func window(_ any: Any?) -> UsageWindow? {
            guard let w = any as? [String: Any], let used = (w["usedPercent"] as? NSNumber)?.doubleValue,
                  used.isFinite else { return nil }
            let reset = (w["resetsAt"] as? NSNumber)?.doubleValue
            let mins = (w["windowDurationMins"] as? NSNumber)?.doubleValue
            return UsageWindow(percent: Int(used.rounded()),
                               resetsAt: reset.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil },
                               length: mins.flatMap { $0.isFinite && $0 > 0 ? $0 * 60 : nil })
        }
        let reading = CodexReading(session: window(limits["primary"]), weekly: window(limits["secondary"]), at: Date())
        guard reading.session != nil || reading.weekly != nil else {
            throw AppError(.codexMalformed, "rate limits had no usage windows")
        }
        return reading
    }
}

/// A thread-safe one-way switch (the deadline fires on another thread).
private final class Flag {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
