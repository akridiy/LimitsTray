import CLibProc
import Darwin
import Foundation

public struct ProcessDescriptor: Sendable {
    public let pid: pid_t
    public let uid: uid_t
    public let startTime: Date
    public let name: String

    public init(pid: pid_t, uid: uid_t, startTime: Date, name: String) {
        self.pid = pid
        self.uid = uid
        self.startTime = startTime
        self.name = name
    }
}

public enum Sources {
    public static var cacheURL: URL {
        Settings.appSupportDirectory.appendingPathComponent("last.json")
    }

    public static let codexTailBytes: UInt64 = 1024 * 1024
    public static let codexMaxFiles = 20
    public static let antigravityMaxHubFiles = 10

    public static let antigravityProcessNames: Set<String> = [
        "language_server_macos_arm",
        "language_server_macos_x64",
        "language_server_macos",
        "language_server"
    ]

    public static func parseCodex(line: String) -> Snapshot? {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["type"] as? String) == "event_msg",
              let payload = json["payload"] as? [String: Any],
              (payload["type"] as? String) == "token_count",
              let rateLimits = payload["rate_limits"] as? [String: Any],
              let timestampString = json["timestamp"] as? String,
              let timestamp = DateFormatting.parseISO8601(timestampString)
        else {
            return nil
        }

        if let limitId = rateLimits["limit_id"] as? String, limitId != "codex" {
            return nil
        }

        var rows: [Limit] = []
        for key in ["primary", "secondary"] {
            guard let window = rateLimits[key] as? [String: Any],
                  let usedPercent = numberValue(window["used_percent"])
            else {
                continue
            }
            let name: String
            if let minutes = intValue(window["window_minutes"]) {
                switch minutes {
                case 300: name = "5 часов"
                case 10080: name = "Неделя"
                default:
                    name = minutes % 60 == 0 ? "\(minutes / 60) ч" : "\(minutes) мин"
                }
            } else {
                name = key == "primary" ? "Основной" : "Дополнительный"
            }

            let left = min(100, max(0, 100 - usedPercent))
            let reset = int64Value(window["resets_at"]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
            rows.append(Limit(name: name, left: left, reset: reset))
        }

        return rows.isEmpty ? nil : Snapshot(at: timestamp, rows: rows, source: .fallbackLogs)
    }

    public static func codex(sessionsRoot: URL? = nil) -> Snapshot? {
        let root: URL
        if let provided = sessionsRoot {
            root = provided
        } else if let env = ProcessInfo.processInfo.environment["CODEX_HOME"], !env.isEmpty {
            root = URL(fileURLWithPath: env, isDirectory: true).appendingPathComponent("sessions", isDirectory: true)
        } else {
            root = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex", isDirectory: true)
                .appendingPathComponent("sessions", isDirectory: true)
        }

        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var candidates: [(url: URL, modified: Date)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "jsonl" else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate
            else {
                continue
            }
            candidates.append((fileURL, modified))
        }

        candidates.sort { $0.modified > $1.modified }
        var best: Snapshot?

        for candidate in candidates.prefix(codexMaxFiles) {
            if let currentBest = best, candidate.modified < currentBest.at {
                break
            }
            guard let text = readTailUTF8(url: candidate.url, maxBytes: codexTailBytes) else {
                continue
            }
            let lines = text.components(separatedBy: .newlines)
            for line in lines {
                guard line.contains("\"rate_limits\":{"), line.contains("\"token_count\"") else {
                    continue
                }
                if let snapshot = parseCodex(line: line) {
                    if best == nil || snapshot.at > best!.at {
                        best = snapshot
                    }
                }
            }
        }
        return best
    }

    private static func readTailUTF8(url: URL, maxBytes: UInt64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let size: UInt64
        do {
            size = try handle.seekToEnd()
        } catch {
            return nil
        }
        let start = size > maxBytes ? size - maxBytes : 0
        do {
            try handle.seek(toOffset: start)
            let data = try handle.readToEnd() ?? Data()
            guard !data.isEmpty else { return nil }
            var slice = data
            if start > 0 {
                // Skip the potentially partial first line after seeking into the middle of a file.
                if let nl = slice.firstIndex(of: 10) {
                    slice = slice[slice.index(after: nl)...]
                } else {
                    return nil
                }
            }
            return String(decoding: slice, as: UTF8.self)
        } catch {
            return nil
        }
    }

    public static func models(from configs: [[String: Any]]) -> [Limit] {
        var rows: [Limit] = []
        for config in configs {
            guard let label = config["label"] as? String,
                  let quotaInfo = config["quotaInfo"] as? [String: Any]
            else {
                continue
            }
            let reset = DateFormatting.parseISO8601(quotaInfo["resetTime"] as? String)
            let left: Double?
            if let fraction = numberValue(quotaInfo["remainingFraction"]) {
                left = min(100, max(0, fraction * 100))
            } else if reset != nil {
                left = 0
            } else {
                left = nil
            }
            rows.append(Limit(name: label, left: left, reset: reset))
        }

        // Collapse effort variants (High / Medium / Low / etc.) when they share identical quota and reset.
        let pattern = try? NSRegularExpression(pattern: #" \((XHigh|High|Medium|Low|Minimal)\)$"#)
        var order: [String] = []
        var grouped: [String: [Limit]] = [:]
        for row in rows {
            let key: String
            if let pattern = pattern {
                let range = NSRange(row.name.startIndex..<row.name.endIndex, in: row.name)
                key = pattern.stringByReplacingMatches(in: row.name, range: range, withTemplate: "")
            } else {
                key = row.name
            }
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = []
            }
            grouped[key]?.append(row)
        }

        var collapsed: [Limit] = []
        for key in order {
            guard let items = grouped[key], let first = items.first else { continue }
            let uniquePairs = Set(items.map { QuotaPair(left: $0.left, reset: $0.reset) })
            if uniquePairs.count == 1 {
                collapsed.append(Limit(name: key, left: first.left, reset: first.reset))
            } else {
                collapsed.append(contentsOf: items)
            }
        }
        return collapsed
    }

    public static func quotas(groups: [[String: Any]], models: [Limit]) -> [Limit] {
        var rows: [Limit] = []
        var covered = Set<String>()
        let modelsSuffix = try? NSRegularExpression(pattern: #" Models$"#)

        for group in groups {
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            let rawName = (group["displayName"] as? String) ?? ""
            let name: String
            if let modelsSuffix = modelsSuffix {
                let range = NSRange(rawName.startIndex..<rawName.endIndex, in: rawName)
                name = modelsSuffix.stringByReplacingMatches(in: rawName, range: range, withTemplate: "")
            } else {
                name = rawName
            }

            let sortedBuckets = buckets.sorted { a, b in
                bucketOrder(a["window"] as? String) < bucketOrder(b["window"] as? String)
            }

            for bucket in sortedBuckets {
                let period: String
                if let window = bucket["window"] as? String {
                    switch window {
                    case "5h": period = "5 часов"
                    case "daily", "24h": period = "Сутки"
                    case "weekly", "7d": period = "Неделя"
                    default: period = window
                    }
                } else {
                    period = (bucket["displayName"] as? String) ?? ""
                }

                let reset = DateFormatting.parseISO8601(bucket["resetTime"] as? String)
                let fraction = numberValue(bucket["remainingFraction"])
                if fraction == nil && reset == nil { continue }
                let left = min(100, max(0, (fraction ?? 0) * 100))
                let title = name.isEmpty ? period : "\(name) · \(period)"
                rows.append(Limit(name: title, left: left, reset: reset))
                if !name.isEmpty {
                    covered.insert(name)
                }
            }
        }

        if rows.isEmpty {
            var seenOrder: [CollapsedModelKey] = []
            var counts: [CollapsedModelKey: Int] = [:]
            var samples: [CollapsedModelKey: Limit] = [:]
            for model in models {
                let groupName = (model.name.hasPrefix("Gemini ") && model.left != nil) ? "Gemini" : model.name
                let key = CollapsedModelKey(name: groupName, left: model.left, reset: model.reset)
                if counts[key] == nil {
                    seenOrder.append(key)
                    counts[key] = 1
                    samples[key] = model
                } else {
                    counts[key, default: 0] += 1
                }
            }
            return seenOrder.compactMap { key in
                guard let sample = samples[key] else { return nil }
                return (counts[key] ?? 0) > 1
                    ? Limit(name: key.name, left: sample.left, reset: sample.reset)
                    : sample
            }
        }

        for model in models {
            let isCovered = covered.contains { name in
                model.name == name || model.name.hasPrefix(name + " ")
            }
            if !isCovered {
                rows.append(model)
            }
        }
        return rows
    }

    public static func antigravity(now: Date = Date()) -> Snapshot? {
        let currentUID = getuid()
        let servers = runningAntigravityServers(uid: currentUID)
        if servers.isEmpty { return nil }

        let fm = FileManager.default
        let geminiRoot = fm.homeDirectoryForCurrentUser.appendingPathComponent(".gemini", isDirectory: true)
        for folder in ["antigravity", "antigravity-cli"] {
            let daemonDir = geminiRoot
                .appendingPathComponent(folder, isDirectory: true)
                .appendingPathComponent("daemon", isDirectory: true)
            guard let files = try? fm.contentsOfDirectory(
                at: daemonDir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            let hubs = files
                .filter { $0.lastPathComponent.hasPrefix("hub_") && $0.pathExtension.lowercased() == "json" }
                .compactMap { url -> (url: URL, modified: Date)? in
                    guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
                        return nil
                    }
                    return (url, date)
                }
                .sorted { $0.modified > $1.modified }
                .prefix(antigravityMaxHubFiles)

            for hubEntry in hubs {
                guard let data = try? Data(contentsOf: hubEntry.url),
                      let hub = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let pidInt = intValue(hub["pid"]),
                      let port = intValue(hub["httpPort"]),
                      let csrfToken = hub["csrfToken"] as? String,
                      let server = servers[pid_t(pidInt)],
                      server.startTime <= hubEntry.modified
                else {
                    continue
                }

                var modelsList: [Limit] = []
                var accountHash: String? = nil
                if let response = try? LocalServer.postJSON(
                    port: port,
                    expectedPID: server.pid,
                    path: "/exa.language_server_pb.LanguageServerService/GetUserStatus",
                    csrfToken: csrfToken
                ),
                   (200..<300).contains(response.statusCode),
                   let obj = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                   let userStatus = obj["userStatus"] as? [String: Any] {
                    accountHash = BurnHistory.hashAccount(
                        (userStatus["email"] as? String) ?? (userStatus["userId"] as? String)
                    )
                    if let cascade = userStatus["cascadeModelConfigData"] as? [String: Any],
                       let configs = cascade["clientModelConfigs"] as? [[String: Any]] {
                        modelsList = models(from: configs)
                    }
                }

                var groupsList: [[String: Any]] = []
                if let response = try? LocalServer.postJSON(
                    port: port,
                    expectedPID: server.pid,
                    path: "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary",
                    csrfToken: csrfToken
                ),
                   (200..<300).contains(response.statusCode),
                   let obj = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                   let resp = obj["response"] as? [String: Any],
                   let groups = resp["groups"] as? [[String: Any]] {
                    groupsList = groups
                }

                let rows = quotas(groups: groupsList, models: modelsList)
                if !rows.isEmpty {
                    return Snapshot(at: now, rows: rows, account: accountHash, source: .live)
                }
            }
        }
        return nil
    }

    public static func saveCache(_ snapshot: Snapshot, to url: URL = cacheURL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try DateFormatting.makeEncoder().encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            // Cache write failures should not crash the widget.
        }
    }

    public static func loadCache(from url: URL = cacheURL) -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? DateFormatting.makeDecoder().decode(Snapshot.self, from: data)
    }

    private static func runningAntigravityServers(uid: uid_t) -> [pid_t: ProcessDescriptor] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let count = lt_list_pids(&pids, Int32(pids.count))
        guard count > 0 else { return [:] }

        var result: [pid_t: ProcessDescriptor] = [:]
        var nameBuffer = [CChar](repeating: 0, count: 1024)
        for i in 0..<Int(count) {
            let pid = pids[i]
            if pid <= 0 { continue }
            var procUID: uid_t = 0
            var startEpoch: Double = 0
            nameBuffer[0] = 0
            guard lt_process_info(pid, &procUID, &startEpoch, &nameBuffer, nameBuffer.count) == 0 else {
                continue
            }
            guard procUID == uid else { continue }
            let name = String(cString: nameBuffer)
            if antigravityProcessNames.contains(name) || name.hasPrefix("language_server_macos") {
                result[pid] = ProcessDescriptor(
                    pid: pid,
                    uid: procUID,
                    startTime: Date(timeIntervalSince1970: startEpoch),
                    name: name
                )
            }
        }
        return result
    }

    private static func bucketOrder(_ window: String?) -> Int {
        switch window {
        case "5h": return 0
        case "daily", "24h": return 1
        default: return 2
        }
    }

    private static func numberValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }

    private static func int64Value(_ any: Any?) -> Int64? {
        if let i = any as? Int64 { return i }
        if let i = any as? Int { return Int64(i) }
        if let n = any as? NSNumber { return n.int64Value }
        return nil
    }

    private struct QuotaPair: Hashable {
        let left: Double?
        let reset: Date?
    }

    private struct CollapsedModelKey: Hashable {
        let name: String
        let left: Double?
        let reset: Date?
    }
}
