import Darwin
import Foundation

public enum CodexFetchStatus: String, Equatable, Sendable {
    case ok
    case unavailable
    case transientError
    case authOrPolicyError
    case invalidResponse
}

public struct CodexReadResult: Equatable, Sendable {
    public let status: CodexFetchStatus
    public let snapshot: Snapshot?

    public init(status: CodexFetchStatus, snapshot: Snapshot? = nil) {
        self.status = status
        self.snapshot = snapshot
    }
}

public struct CodexCommand: Equatable, Sendable {
    public let executablePath: String
    public let arguments: [String]

    public init(executablePath: String, arguments: [String]) {
        self.executablePath = executablePath
        self.arguments = arguments
    }
}

public enum CodexLive {
    public static let clientVersion = "1.3.0"
    public static let defaultTimeout: TimeInterval = 8
    public static let maxLinesPerResponse = 256
    private static let forbiddenPathScalars: Set<UnicodeScalar> = [
        "\0", "\r", "\n", "\"", "&", "|", "^", "<", ">", "%"
    ]
    private static let defaultFallbackDirs = ["/opt/homebrew/bin", "/usr/local/bin"]

    private static let overrideLock = NSLock()
    private static var _readerOverride: (() -> CodexReadResult)?

    public static var readerOverride: (() -> CodexReadResult)? {
        get {
            overrideLock.lock()
            defer { overrideLock.unlock() }
            return _readerOverride
        }
        set {
            overrideLock.lock()
            defer { overrideLock.unlock() }
            _readerOverride = newValue
        }
    }

    public static func buildInitializeRequest(id: Int = 1) -> String {
        let payload: [String: Any] = [
            "id": id,
            "method": "initialize",
            "params": [
                "clientInfo": [
                    "name": "LimitsTray",
                    "title": "LimitsTray",
                    "version": clientVersion
                ]
            ]
        ]
        return serializeJSON(payload)
    }

    public static func buildInitializedNotification() -> String {
        #"{"method":"initialized"}"#
    }

    public static func buildRateLimitsReadRequest(id: Int = 2) -> String {
        let payload: [String: Any] = [
            "id": id,
            "method": "account/rateLimits/read"
        ]
        return serializeJSON(payload)
    }

    public static func read(timeout: TimeInterval = defaultTimeout) -> CodexReadResult {
        if let testReader = readerOverride {
            return testReader()
        }

        guard let command = resolveCommand() else {
            return CodexReadResult(status: .unavailable, snapshot: nil)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executablePath)
        process.arguments = command.arguments

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return CodexReadResult(status: .transientError, snapshot: nil)
        }

        let timeoutLock = NSLock()
        var didTimeout = false
        let timeoutItem = DispatchWorkItem {
            timeoutLock.lock()
            didTimeout = true
            timeoutLock.unlock()
            safeCloseProcess(process, stdinHandle: stdinPipe.fileHandleForWriting)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutItem)

        // Drain stderr continuously without exposing or logging its contents.
        let stderrDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            drain(fileHandle: stderrPipe.fileHandleForReading)
            stderrDone.signal()
        }

        defer {
            timeoutItem.cancel()
            safeCloseProcess(process, stdinHandle: stdinPipe.fileHandleForWriting)
            try? stdoutPipe.fileHandleForReading.close()
            _ = stderrDone.wait(timeout: .now() + 0.25)
            try? stderrPipe.fileHandleForReading.close()
        }

        func isTimedOut() -> Bool {
            timeoutLock.lock()
            defer { timeoutLock.unlock() }
            return didTimeout
        }

        var lineReader = PipeLineReader(fileHandle: stdoutPipe.fileHandleForReading)

        guard writeLine(buildInitializeRequest(id: 1), to: stdinPipe.fileHandleForWriting) else {
            return CodexReadResult(status: .transientError, snapshot: nil)
        }
        guard let initResp = readMatchingResponse(from: &lineReader, expectedId: 1) else {
            return CodexReadResult(status: isTimedOut() ? .transientError : .invalidResponse, snapshot: nil)
        }
        if let initErr = initResp["error"] {
            return CodexReadResult(status: classifyError(initErr), snapshot: nil)
        }

        guard writeLine(buildInitializedNotification(), to: stdinPipe.fileHandleForWriting),
              writeLine(buildRateLimitsReadRequest(id: 2), to: stdinPipe.fileHandleForWriting)
        else {
            return CodexReadResult(status: .transientError, snapshot: nil)
        }
        guard let rateResp = readMatchingResponse(from: &lineReader, expectedId: 2) else {
            return CodexReadResult(status: isTimedOut() ? .transientError : .invalidResponse, snapshot: nil)
        }
        if let rateErr = rateResp["error"] {
            return CodexReadResult(status: classifyError(rateErr), snapshot: nil)
        }

        guard let snapshot = parseRateLimitsResult(rateResp["result"], observedAt: Date()) else {
            return CodexReadResult(status: .invalidResponse, snapshot: nil)
        }
        return CodexReadResult(status: .ok, snapshot: snapshot)
    }

    public static func parseRateLimitsResult(_ resultNode: Any?, observedAt: Date) -> Snapshot? {
        guard let result = resultNode as? [String: Any] else {
            return nil
        }

        let selected: [String: Any]?
        if let map = result["rateLimitsByLimitId"] as? [String: Any] {
            // Strictly select "codex" when the map is present; never fall back to rateLimits.
            selected = map["codex"] as? [String: Any]
        } else if result["rateLimitsByLimitId"] != nil {
            return nil
        } else if let legacy = result["rateLimits"] as? [String: Any] {
            let limitId = legacy["limitId"] as? String
            if limitId == nil || limitId == "codex" {
                selected = legacy
            } else {
                selected = nil
            }
        } else {
            selected = nil
        }

        guard let selected = selected else {
            return nil
        }

        let rawAccount = (selected["accountId"] as? String) ?? (result["accountId"] as? String)
        let accountHash = BurnHistory.hashAccount(rawAccount)

        var rows: [Limit] = []
        for key in ["primary", "secondary"] {
            guard let w = selected[key] as? [String: Any] else { continue }

            let used = numberValue(w["usedPercent"])
            let mins = intValue(w["windowDurationMins"])
            let reset = epochSeconds(w["resetsAt"])

            // Skip completely empty window entries; keep entries with metadata so missing usedPercent displays "—" (never 0).
            if used == nil && mins == nil && reset == nil {
                continue
            }

            let name: String
            if let n = mins, n > 0 {
                switch n {
                case 300: name = "5 часов"
                case 10080: name = "Неделя"
                default:
                    name = n % 60 == 0 ? "\(n / 60) ч" : "\(n) мин"
                }
            } else {
                name = key == "primary" ? "Основной" : "Дополнительный"
            }

            let left = used.map { min(100.0, max(0.0, 100.0 - $0)) }
            rows.append(Limit(name: name, left: left, reset: reset))
        }

        return rows.isEmpty ? nil : Snapshot(at: observedAt, rows: rows, account: accountHash, source: .live)
    }

    public static func readMatchingResponse(from lines: [String], expectedId: Int) -> [String: Any]? {
        var index = 0
        return readMatchingResponse(expectedId: expectedId) {
            guard index < lines.count else { return nil }
            defer { index += 1 }
            return lines[index]
        }
    }

    public static func readMatchingResponse(expectedId: Int, nextLine: () -> String?) -> [String: Any]? {
        var linesSeen = 0
        while linesSeen < maxLinesPerResponse {
            guard let line = nextLine() else { return nil }
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            linesSeen += 1

            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }
            if intValue(obj["id"]) == expectedId {
                return obj
            }
        }
        return nil
    }

    private static func readMatchingResponse(from reader: inout PipeLineReader, expectedId: Int) -> [String: Any]? {
        readMatchingResponse(expectedId: expectedId) {
            reader.nextLine()
        }
    }

    public static func classifyError(_ errorNode: Any?) -> CodexFetchStatus {
        guard let err = errorNode as? [String: Any] else {
            return .transientError
        }
        if let code = intValue(err["code"]),
           code == 401 || code == 403 || code == -32001 || code == -32002 || code == -32003 {
            return .authOrPolicyError
        }
        let msg = ((err["message"] as? String) ?? "").lowercased()
        let authKeywords = [
            "unauthorized", "unauthenticated", "auth", "login",
            "forbidden", "policy", "permission", "api key", "api_key"
        ]
        if authKeywords.contains(where: { msg.contains($0) }) {
            return .authOrPolicyError
        }
        return .transientError
    }

    public static func resolveCommand(
        pathEnv: String? = nil,
        fileManager: FileManager = .default
    ) -> CodexCommand? {
        let rawPath = pathEnv ?? (ProcessInfo.processInfo.environment["PATH"] ?? "")
        var dirs = rawPath
            .split(separator: ":")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if pathEnv == nil {
            for fallback in defaultFallbackDirs where !dirs.contains(fallback) {
                dirs.append(fallback)
            }
        }

        for dir in dirs {
            guard isSafePath(dir) else { continue }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            let candidate = (dir as NSString).appendingPathComponent("codex")
            if isSafePath(candidate), fileManager.isExecutableFile(atPath: candidate) {
                return CodexCommand(
                    executablePath: candidate,
                    arguments: ["app-server", "--listen", "stdio://"]
                )
            }
        }
        return nil
    }

    public static func isSafePath(_ path: String) -> Bool {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return !path.unicodeScalars.contains(where: { forbiddenPathScalars.contains($0) })
    }

    private static func serializeJSON(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }

    private static func writeLine(_ line: String, to handle: FileHandle) -> Bool {
        guard let data = (line + "\n").data(using: .utf8) else { return false }
        do {
            try handle.write(contentsOf: data)
            return true
        } catch {
            return false
        }
    }

    private static func drain(fileHandle: FileHandle) {
        let fd = fileHandle.fileDescriptor
        guard fd >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                break
            }
        }
    }

    private static func safeCloseProcess(_ process: Process, stdinHandle: FileHandle) {
        try? stdinHandle.close()
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(0.3)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            _ = Darwin.kill(process.processIdentifier, SIGKILL)
        }
    }

    private static func isBool(_ value: Any?) -> Bool {
        guard let value = value else { return false }
        if value is Bool { return true }
        let num = value as AnyObject
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }

    private static func numberValue(_ any: Any?) -> Double? {
        guard let any = any, !isBool(any) else { return nil }
        if let d = any as? Double { return d.isFinite ? d : nil }
        if let n = any as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        guard let any = any, !isBool(any) else { return nil }
        if let i = any as? Int { return i }
        if let i64 = any as? Int64 {
            return (i64 >= Int64(Int.min) && i64 <= Int64(Int.max)) ? Int(i64) : nil
        }
        if let d = any as? Double {
            guard d.isFinite,
                  abs(d - d.rounded()) < 1e-9,
                  d >= Double(Int.min),
                  d <= Double(Int.max)
            else {
                return nil
            }
            return Int(d.rounded())
        }
        if let n = any as? NSNumber {
            let d = n.doubleValue
            guard d.isFinite,
                  abs(d - d.rounded()) < 1e-9,
                  d >= Double(Int.min),
                  d <= Double(Int.max)
            else {
                return nil
            }
            return Int(d.rounded())
        }
        return nil
    }

    private static func epochSeconds(_ any: Any?) -> Date? {
        guard let any = any, !isBool(any) else { return nil }
        if let l = any as? Int64 {
            return l > 0 ? Date(timeIntervalSince1970: TimeInterval(l)) : nil
        }
        if let i = any as? Int {
            return i > 0 ? Date(timeIntervalSince1970: TimeInterval(i)) : nil
        }
        if let n = any as? NSNumber {
            let d = n.doubleValue
            return (d.isFinite && d > 0) ? Date(timeIntervalSince1970: floor(d)) : nil
        }
        return nil
    }
}

private struct PipeLineReader {
    private let fd: Int32
    private var buffer = Data()
    private var eof = false

    init(fileHandle: FileHandle) {
        self.fd = fileHandle.fileDescriptor
    }

    mutating func nextLine() -> String? {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let nl = buffer.firstIndex(of: 10) {
                var lineData = buffer[..<nl]
                buffer.removeSubrange(...nl)
                if lineData.last == 13 {
                    lineData = lineData.dropLast()
                }
                return String(decoding: lineData, as: UTF8.self)
            }
            if eof {
                guard !buffer.isEmpty else { return nil }
                var lineData = buffer
                buffer.removeAll()
                if lineData.last == 13 {
                    lineData = lineData.dropLast()
                }
                return String(decoding: lineData, as: UTF8.self)
            }
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
            } else if n == 0 {
                eof = true
            } else if errno == EINTR {
                continue
            } else {
                eof = true
            }
        }
    }
}

public final class RefreshCoordinator: @unchecked Sendable {
    public var minHoverInterval: TimeInterval
    public var minBackgroundInterval: TimeInterval
    public var baseBackoff: TimeInterval
    public var maxBackoff: TimeInterval
    public var unavailableBackoff: TimeInterval

    private let lock = NSLock()
    private var _lastLiveAttempt: Date?
    private var _nextAllowedLive: Date?
    private var _consecutiveFailures = 0
    private var _authOrPolicyBlocked = false

    public init(
        minHoverInterval: TimeInterval = 10,
        minBackgroundInterval: TimeInterval = 25,
        baseBackoff: TimeInterval = 15,
        maxBackoff: TimeInterval = 300,
        unavailableBackoff: TimeInterval = 120
    ) {
        self.minHoverInterval = minHoverInterval
        self.minBackgroundInterval = minBackgroundInterval
        self.baseBackoff = baseBackoff
        self.maxBackoff = maxBackoff
        self.unavailableBackoff = unavailableBackoff
    }

    public var lastLiveAttempt: Date? {
        lock.lock()
        defer { lock.unlock() }
        return _lastLiveAttempt
    }

    public var nextAllowedLive: Date? {
        lock.lock()
        defer { lock.unlock() }
        return _nextAllowedLive
    }

    public var consecutiveFailures: Int {
        lock.lock()
        defer { lock.unlock() }
        return _consecutiveFailures
    }

    public var authOrPolicyBlocked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _authOrPolicyBlocked
    }

    public func shouldAttemptLive(now: Date, fromHover: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if _authOrPolicyBlocked { return false }
        if let next = _nextAllowedLive, now < next { return false }
        if let last = _lastLiveAttempt {
            let minGap = fromHover ? minHoverInterval : minBackgroundInterval
            if now.timeIntervalSince(last) < minGap { return false }
        }
        return true
    }

    public func markLiveAttempt(now: Date) {
        lock.lock()
        defer { lock.unlock() }
        _lastLiveAttempt = now
    }

    public func recordLiveResult(_ status: CodexFetchStatus, now: Date) {
        lock.lock()
        defer { lock.unlock() }
        switch status {
        case .ok:
            _consecutiveFailures = 0
            _authOrPolicyBlocked = false
            _nextAllowedLive = nil
        case .authOrPolicyError:
            _consecutiveFailures += 1
            _authOrPolicyBlocked = true
            _nextAllowedLive = .distantFuture
        case .unavailable:
            _consecutiveFailures += 1
            _nextAllowedLive = now.addingTimeInterval(unavailableBackoff)
        case .transientError, .invalidResponse:
            _consecutiveFailures += 1
            let exp = Double(min(_consecutiveFailures - 1, 6))
            let delay = min(maxBackoff, baseBackoff * pow(2.0, exp))
            _nextAllowedLive = now.addingTimeInterval(delay)
        }
    }
}
