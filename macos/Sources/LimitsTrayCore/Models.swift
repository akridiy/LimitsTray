import Foundation

public struct Limit: Codable, Equatable, Sendable {
    public let name: String
    public let left: Double?
    public let reset: Date?

    public init(name: String, left: Double?, reset: Date?) {
        self.name = name
        self.left = left
        self.reset = reset
    }

    public var percentText: String {
        guard let p = left else { return "—" }
        if p > 0 && p < 1 { return "<1%" }
        return String(format: "%.0f%%", p)
    }

    public func resetDateText(timeZone: TimeZone = .current) -> String {
        guard let end = reset else { return "—" }
        return DateFormatting.dayMonthTime(end, timeZone: timeZone)
    }

    public func countdownText(now: Date) -> String {
        guard let end = reset else {
            return left == nil ? "Нет данных" : "Без срока"
        }
        if end <= now { return "Ждём" }
        let totalMinutes = Int(ceil(end.timeIntervalSince(now) / 60.0))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 { return "\(days) д \(hours) ч" }
        if hours > 0 { return "\(hours) ч \(minutes) мин" }
        return "\(minutes) мин"
    }

    public func when(now: Date, timeZone: TimeZone = .current) -> String {
        guard let end = reset else {
            return left == nil ? "Нет данных" : "Срок не указан"
        }
        if end <= now {
            return "Ждём обновления"
        }
        let totalMinutes = Int(ceil(end.timeIntervalSince(now) / 60.0))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        let delta: String
        if days > 0 {
            delta = "\(days) д \(hours) ч"
        } else if hours > 0 {
            delta = "\(hours) ч \(minutes) мин"
        } else {
            delta = "\(minutes) мин"
        }
        return "\(DateFormatting.dayMonthTime(end, timeZone: timeZone))   ·   \(delta)"
    }
}

public enum SourceKind: String, Codable, Equatable, Sendable {
    case unknown
    case live
    case fallbackLogs
    case cache
}

public struct Snapshot: Codable, Equatable, Sendable {
    public let at: Date
    public let rows: [Limit]
    public let account: String?
    public let source: SourceKind

    public init(at: Date, rows: [Limit], account: String? = nil, source: SourceKind = .unknown) {
        self.at = at
        self.rows = rows
        self.account = account
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.at = try container.decode(Date.self, forKey: .at)
        self.rows = try container.decode([Limit].self, forKey: .rows)
        self.account = try container.decodeIfPresent(String.self, forKey: .account)
        self.source = try container.decodeIfPresent(SourceKind.self, forKey: .source) ?? .unknown
    }

    public func hasExpiredReset(now: Date) -> Bool {
        rows.contains { row in
            guard let end = row.reset else { return false }
            return end <= now
        }
    }

    public func isStale(now: Date, maxAge: TimeInterval = 1800) -> Bool {
        return source != .live || hasExpiredReset(now: now) || now.timeIntervalSince(at) > maxAge
    }

    public func withSource(_ source: SourceKind) -> Snapshot {
        Snapshot(at: at, rows: rows, account: account, source: source)
    }
}

public enum DateFormatting {
    public static func dayMonthTime(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "dd.MM HH:mm"
        return formatter.string(from: date)
    }

    public static func timeOnly(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    public static func parseISO8601(_ string: String?) -> Date? {
        guard let string = string, !string.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: string) { return d }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
