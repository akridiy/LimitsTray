import Foundation

public enum ResetNewsError: Error, Equatable {
    case invalidJSON
    case invalidPercent
    case httpStatus(Int)
    case responseTooLarge
    case unexpectedResponse
}

public struct ResetNews: Equatable, Sendable {
    public static let siteURL = URL(string: "https://codex-reset.com/")!
    public static let forecastURL = URL(string: "https://codex-reset.com/api/forecast")!
    public static let userAgent = "LimitsTray/1.1.1 (+https://github.com/akridiy/LimitsTray)"
    public static let maxResponseBytes = 512 * 1024
    public static let minimumInterval: TimeInterval = 15 * 60

    public let updated: Date
    public let last: Date?
    public let day: Int
    public let twoDays: Int
    public let watch: Bool
    public let start: Date?
    public let end: Date?
    public let target: Date?

    public init(
        updated: Date,
        last: Date?,
        day: Int,
        twoDays: Int,
        watch: Bool,
        start: Date?,
        end: Date?,
        target: Date?
    ) {
        self.updated = updated
        self.last = last
        self.day = day
        self.twoDays = twoDays
        self.watch = watch
        self.start = start
        self.end = end
        self.target = target
    }

    public func isFresh(now: Date) -> Bool {
        updated >= now.addingTimeInterval(-3600) && updated <= now.addingTimeInterval(300)
    }

    public func isActive(now: Date) -> Bool {
        watch && (end == nil || end! > now)
    }

    public func schedule(now: Date, timeZone: TimeZone = .current) -> String {
        if !isActive(now: now) {
            return "Нет активных анонсов"
        }
        if let target = target, target > now {
            return Limit(name: "", left: 0, reset: target).when(now: now, timeZone: timeZone)
        }
        if let start = start, let end = end, start < end {
            return "\(DateFormatting.dayMonthTime(start, timeZone: timeZone)) – \(DateFormatting.dayMonthTime(end, timeZone: timeZone))"
        }
        return "Время пока не указано"
    }

    public func notification(previous: ResetNews?, now: Date, timeZone: TimeZone = .current) -> String? {
        guard let previous = previous, isFresh(now: now), updated > previous.updated else {
            return nil
        }
        if let last = last, last > (previous.last ?? previous.updated), last <= now {
            return "Зафиксирован сброс Codex в \(DateFormatting.timeOnly(last, timeZone: timeZone)). Проверьте свои лимиты."
        }
        if isActive(now: now),
           (!previous.isActive(now: now) || start != previous.start || target != previous.target) {
            return "Возможен сброс Codex. \(schedule(now: now, timeZone: timeZone))"
        }
        return nil
    }

    public static func parse(data: Data) throws -> ResetNews {
        guard data.count <= maxResponseBytes else {
            throw ResetNewsError.responseTooLarge
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let updated = DateFormatting.parseISO8601(root["updated_at"] as? String),
              let probabilities = root["probabilities"] as? [String: Any]
        else {
            throw ResetNewsError.invalidJSON
        }

        func percent(_ field: String) throws -> Int {
            guard let num = probabilities[field] as? NSNumber else {
                throw ResetNewsError.invalidPercent
            }
            let value = num.intValue
            guard (0...100).contains(value) else {
                throw ResetNewsError.invalidPercent
            }
            return value
        }

        let day = try percent("rounded_24h")
        let twoDays = try percent("rounded_48h")
        let last = DateFormatting.parseISO8601(root["last_reset_at"] as? String)

        let alert = root["latest_alert"] as? [String: Any]
        let watch = (alert?["kind"] as? String) == "watch" && (alert?["state"] as? String) == "active"
        let window = watch ? (alert?["window"] as? [String: Any]) : nil
        let start = DateFormatting.parseISO8601(window?["start_at"] as? String)
        let end = DateFormatting.parseISO8601(window?["end_at"] as? String)
        let target = DateFormatting.parseISO8601(window?["target_at"] as? String)

        return ResetNews(
            updated: updated,
            last: last,
            day: day,
            twoDays: twoDays,
            watch: watch,
            start: start,
            end: end,
            target: target
        )
    }

    public static func parseRetryAfter(_ value: String?, now: Date = Date()) -> Date? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(trimmed), seconds > 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "EEE',' dd MMM yyyy HH':'mm':'ss z",
            "EEEE',' dd'-'MMM'-'yy HH':'mm':'ss z",
            "EEE MMM d HH':'mm':'ss yyyy"
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }
}

public final class ResetNewsClient {
    private let session: URLSession
    private let endpoint: URL
    public private(set) var nextCheck: Date = .distantPast

    public init(session: URLSession? = nil, endpoint: URL = ResetNews.forecastURL) {
        self.endpoint = endpoint
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 12
            config.httpCookieAcceptPolicy = .never
            config.httpShouldSetCookies = false
            self.session = URLSession(configuration: config, delegate: NoRedirectDelegate.shared, delegateQueue: nil)
        }
    }

    public func fetch(now: Date = Date()) async throws -> ResetNews {
        nextCheck = now.addingTimeInterval(ResetNews.minimumInterval)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.setValue(ResetNews.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ResetNewsError.unexpectedResponse
        }
        if let retryAfter = ResetNews.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"), now: now),
           retryAfter > nextCheck {
            nextCheck = retryAfter
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ResetNewsError.httpStatus(http.statusCode)
        }
        return try ResetNews.parse(data: data)
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    static let shared = NoRedirectDelegate()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
