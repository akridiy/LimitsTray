import CryptoKit
import Foundation

public enum BurnStatus: String, Codable, Equatable, Sendable {
    case unknown
    case ok
    case warning
    case critical
}

public struct BurnPoint: Codable, Equatable, Sendable {
    public let at: Date
    public let left: Double

    public init(at: Date, left: Double) {
        self.at = at
        self.left = left
    }
}

public struct BurnSeries: Codable, Equatable, Sendable {
    public var source: String
    public var window: String
    public var account: String?
    public var reset: Date?
    public var epoch: Int64
    public var points: [BurnPoint]

    public init(
        source: String,
        window: String,
        account: String? = nil,
        reset: Date? = nil,
        epoch: Int64 = 1,
        points: [BurnPoint] = []
    ) {
        self.source = source
        self.window = window
        self.account = account
        self.reset = reset
        self.epoch = epoch
        self.points = points
    }
}

public struct BurnForecast: Equatable, Sendable {
    public let status: BurnStatus
    public let ratePerHour: Double?
    public let runwayHours: Double?
    public let projectedPct: Double?
    public let deficitHours: Double?
    public let isVolatile: Bool
    public let minRate: Double?
    public let maxRate: Double?
    public let line1: String
    public let line2: String

    public var icon: String {
        switch status {
        case .ok: return "🟢"
        case .warning: return "🟡"
        case .critical: return "🔴"
        case .unknown: return "⚪"
        }
    }

    public func simpleText(now: Date, timeZone: TimeZone = .current) -> String {
        if status == .unknown || isVolatile {
            return "Прогноз недоступен"
        }

        if status == .critical {
            guard let runwayH = runwayHours, runwayH > 0, runwayH.isFinite else {
                return "Прогноз недоступен"
            }
            let exhaustAt = now.addingTimeInterval(runwayH * 3600.0)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = runwayH > 24 ? "dd.MM HH:mm" : "HH:mm"
            return "Хватит примерно на \(BurnStore.formatDuration(runwayH)) (до \(formatter.string(from: exhaustAt)))"
        }

        return projectedPct != nil ? "Хватит до сброса" : "Прогноз недоступен"
    }

    public init(
        status: BurnStatus,
        ratePerHour: Double?,
        runwayHours: Double?,
        projectedPct: Double?,
        deficitHours: Double?,
        isVolatile: Bool,
        minRate: Double?,
        maxRate: Double?,
        line1: String,
        line2: String
    ) {
        self.status = status
        self.ratePerHour = ratePerHour
        self.runwayHours = runwayHours
        self.projectedPct = projectedPct
        self.deficitHours = deficitHours
        self.isVolatile = isVolatile
        self.minRate = minRate
        self.maxRate = maxRate
        self.line1 = line1
        self.line2 = line2
    }
}

public enum BurnHistory {
    public static var defaultURL: URL {
        Settings.appSupportDirectory.appendingPathComponent("burn_history.json")
    }

    public static func isWeekly(_ window: String) -> Bool {
        let lower = window.lowercased()
        return lower.contains("неделя") || lower.contains("weekly") || lower.contains("7d")
    }

    public static func hashAccount(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let digest = SHA256.hash(data: Data(raw.lowercased().utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}

public final class BurnStore {
    private let fileURL: URL?
    private var series: [String: BurnSeries] = [:]
    private var dirty = false

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
    }

    public var all: [BurnSeries] {
        Array(series.values)
    }

    public static func load(from fileURL: URL? = defaultURLFallback) -> BurnStore {
        let store = BurnStore(fileURL: fileURL)
        guard let url = fileURL, FileManager.default.fileExists(atPath: url.path) else {
            return store
        }
        do {
            let data = try Data(contentsOf: url)
            let list = try DateFormatting.makeDecoder().decode([BurnSeries].self, from: data)
            for s in list where !s.source.isEmpty && !s.window.isEmpty {
                store.series["\(s.source)\n\(s.window)"] = s
            }
        } catch {
            // Corrupt or unreadable history should not break the widget.
        }
        return store
    }

    private static var defaultURLFallback: URL {
        BurnHistory.defaultURL
    }

    @discardableResult
    public func recordSnapshot(source: String, snapshot: Snapshot?) -> Bool {
        guard let snapshot = snapshot else { return false }
        var changed = false
        for row in snapshot.rows {
            guard let left = row.left else { continue }
            if record(
                source: source,
                window: row.name,
                remainingPct: left,
                reset: row.reset,
                observedAt: snapshot.at,
                accountHash: snapshot.account
            ) {
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    public func record(
        source: String,
        window: String,
        remainingPct: Double,
        reset: Date?,
        observedAt: Date,
        accountHash: String? = nil
    ) -> Bool {
        let clamped = min(100, max(0, remainingPct))
        let key = "\(source)\n\(window)"

        if var s = series[key] {
            let last = s.points.last
            let accountChanged =
                (accountHash != nil && s.account != nil && accountHash != s.account)
                || ((accountHash == nil) != (s.account == nil) && !s.points.isEmpty)
            let resetChanged: Bool
            if let r1 = reset, let r2 = s.reset {
                resetChanged = abs(r1.timeIntervalSince(r2)) > 300
            } else {
                resetChanged = (reset == nil) != (s.reset == nil)
            }

            // Ignore duplicate or out-of-order snapshots (except when account/reset clearly changed).
            if !accountChanged && !resetChanged, let last = last, observedAt <= last.at {
                return false
            }

            let quotaIncreased = last.map { clamped > $0.left + 1.0 } ?? false
            if accountChanged || resetChanged || quotaIncreased {
                s.epoch += 1
                s.account = accountHash
                s.reset = reset
                s.points.removeAll()
            } else if let reset = reset {
                s.reset = reset
            }

            s.points.append(BurnPoint(at: observedAt, left: clamped))
            Self.prune(&s, now: observedAt)
            series[key] = s
        } else {
            var s = BurnSeries(
                source: source,
                window: window,
                account: accountHash,
                reset: reset,
                epoch: 1,
                points: [BurnPoint(at: observedAt, left: clamped)]
            )
            Self.prune(&s, now: observedAt)
            series[key] = s
        }

        dirty = true
        return true
    }

    private static func prune(_ s: inout BurnSeries, now: Date) {
        let weekly = BurnHistory.isWeekly(s.window)
        let maxAge: TimeInterval = weekly ? 24 * 3600 : 6 * 3600
        let maxCount = weekly ? 240 : 120
        let cutoff = now.addingTimeInterval(-maxAge)
        if let first = s.points.first, first.at < cutoff {
            s.points.removeAll { $0.at < cutoff }
        }
        if s.points.count > maxCount {
            s.points.removeFirst(s.points.count - maxCount)
        }
    }

    public func evaluate(source: String, row: Limit, now: Date) -> BurnForecast {
        if let end = row.reset, end <= now {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Ожидается обновление", line2: "Ожидается обновление"
            )
        }
        guard let leftRaw = row.left else {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Нет данных", line2: "Недостаточно данных"
            )
        }
        let left = min(100, max(0, leftRaw))
        if left <= 0 {
            let deficit = row.reset.map { max(0, $0.timeIntervalSince(now) / 3600.0) }
            return BurnForecast(
                status: .critical, ratePerHour: nil, runwayHours: 0,
                projectedPct: 0, deficitHours: deficit, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Квота исчерпана", line2: "Квота исчерпана"
            )
        }

        let key = "\(source)\n\(row.name)"
        guard let s = series[key], !s.points.isEmpty else {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Мало данных", line2: "Недостаточно данных"
            )
        }
        return Self.evaluateSeries(s, remainingPct: left, reset: row.reset, now: now)
    }

    public static func evaluateSeries(
        _ s: BurnSeries,
        remainingPct: Double,
        reset: Date?,
        now: Date
    ) -> BurnForecast {
        let left = min(100, max(0, remainingPct))
        if let end = reset, end <= now {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Ожидается обновление", line2: "Ожидается обновление"
            )
        }
        if left <= 0 {
            let deficit = reset.map { max(0, $0.timeIntervalSince(now) / 3600.0) }
            return BurnForecast(
                status: .critical, ratePerHour: nil, runwayHours: 0,
                projectedPct: 0, deficitHours: deficit, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Квота исчерпана", line2: "Квота исчерпана"
            )
        }

        let weekly = BurnHistory.isWeekly(s.window)
        let staleLimit: TimeInterval = weekly ? 6 * 3600 : 3600
        let lookback: TimeInterval = weekly ? 24 * 3600 : 7200

        guard let last = s.points.last else {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Мало данных", line2: "Недостаточно данных"
            )
        }

        if now.timeIntervalSince(last.at) > staleLimit {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Данные устарели", line2: "Обновите сеанс"
            )
        }

        let resetMismatch: Bool
        if let r1 = reset, let r2 = s.reset {
            resetMismatch = abs(r1.timeIntervalSince(r2)) > 300
        } else {
            resetMismatch = (reset == nil) != (s.reset == nil)
        }
        if resetMismatch {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Мало данных", line2: "Недостаточно данных"
            )
        }

        let windowStart = now.addingTimeInterval(-lookback)
        let sample = s.points
            .filter { $0.at >= windowStart && $0.at <= now }
            .sorted { $0.at < $1.at }

        guard sample.count >= 3,
              let first = sample.first,
              let sampleLast = sample.last,
              sampleLast.at.timeIntervalSince(first.at) >= 15 * 60
        else {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Мало данных", line2: "Недостаточно данных"
            )
        }

        // Theil-Sen median slope: resistant to isolated spikes and uneven polling intervals.
        var rates: [Double] = []
        for i in 0..<sample.count {
            for j in (i + 1)..<sample.count {
                let dtH = sample[j].at.timeIntervalSince(sample[i].at) / 3600.0
                if dtH < 1.0 / 60.0 { continue }
                let leftI = min(100, max(0, sample[i].left))
                let leftJ = min(100, max(0, sample[j].left))
                rates.append(-(leftJ - leftI) / dtH)
            }
        }
        guard !rates.isEmpty else {
            return BurnForecast(
                status: .unknown, ratePerHour: nil, runwayHours: nil,
                projectedPct: nil, deficitHours: nil, isVolatile: false,
                minRate: nil, maxRate: nil,
                line1: "Мало данных", line2: "Недостаточно данных"
            )
        }

        rates.sort()
        let medianRate = max(0, percentile(rates, 0.5))
        let q1 = max(0, percentile(rates, 0.25))
        let q3 = max(0, percentile(rates, 0.75))
        let iqr = max(0, q3 - q1)
        let isVolatile = medianRate >= 0.5 && iqr > max(2.0, medianRate * 0.75)

        if medianRate < 0.05 {
            let zeroStatus: BurnStatus = left < 5 ? .warning : .ok
            let roundedLeft = String(format: "%.0f", left)
            let line2: String
            if reset != nil {
                line2 = left < 5 ? "На грани · к сбросу ~\(roundedLeft)%" : "К сбросу ~\(roundedLeft)%"
            } else {
                line2 = left < 5 ? "Мало остатка" : "Хватит"
            }
            return BurnForecast(
                status: zeroStatus, ratePerHour: 0, runwayHours: nil,
                projectedPct: left, deficitHours: 0, isVolatile: false,
                minRate: 0, maxRate: 0,
                line1: "Расход не наблюдался", line2: line2
            )
        }

        let runwayH = left / medianRate
        let rateText = isVolatile
            ? "−\(formatRate(q1))…\(formatRate(q3)) п.п./ч"
            : "−\(formatRate(medianRate)) п.п./ч"
        let runwayText: String
        if weekly {
            runwayText = runwayH > 168 ? ">7 д" : "~\(formatDuration(runwayH))"
        } else {
            runwayText = runwayH > 24 ? ">24 ч" : "~\(formatDuration(runwayH))"
        }
        let line1 = "\(rateText) · \(runwayText)"

        guard let target = reset else {
            let st: BurnStatus = (left < 5 || runwayH < 1) ? .warning : .ok
            return BurnForecast(
                status: st, ratePerHour: medianRate, runwayHours: runwayH,
                projectedPct: nil, deficitHours: nil, isVolatile: isVolatile,
                minRate: q1, maxRate: q3,
                line1: line1, line2: st == .warning ? "Мало остатка" : "Темп в норме"
            )
        }

        let hoursLeft = target.timeIntervalSince(now) / 3600.0
        let projected = left - medianRate * hoursLeft
        let deficit = max(0, hoursLeft - runwayH)

        let status: BurnStatus
        var verdict: String
        if projected < 0 || runwayH < 0.85 * hoursLeft {
            status = .critical
            verdict = deficit >= 1.0 / 60.0
                ? "На \(formatDuration(deficit)) не хватит"
                : "Вероятно не хватит"
        } else if projected < 5 || runwayH < 1.15 * hoursLeft {
            status = .warning
            verdict = "На грани · ~\(String(format: "%.0f", max(0, projected)))%"
        } else {
            status = .ok
            verdict = "К сбросу ~\(String(format: "%.0f", min(100, projected)))%"
        }

        if isVolatile {
            verdict += " · неустойчивый темп"
        }

        return BurnForecast(
            status: status, ratePerHour: medianRate, runwayHours: runwayH,
            projectedPct: projected, deficitHours: deficit, isVolatile: isVolatile,
            minRate: q1, maxRate: q3, line1: line1, line2: verdict
        )
    }

    public func clear() {
        series.removeAll()
        dirty = false
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func save() {
        guard let url = fileURL, dirty else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try DateFormatting.makeEncoder().encode(Array(series.values))
            let tmp = url.appendingPathExtension("tmp")
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: url)
            }
            dirty = false
        } catch {
            // Keep working in-memory if disk write fails.
        }
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        if sorted.count == 1 { return sorted[0] }
        let idx = p * Double(sorted.count - 1)
        let lo = Int(floor(idx))
        let hi = Int(ceil(idx))
        return lo == hi ? sorted[lo] : sorted[lo] + (sorted[hi] - sorted[lo]) * (idx - Double(lo))
    }

    private static func formatRate(_ r: Double) -> String {
        if r < 10 && abs(r - r.rounded()) >= 0.05 {
            return String(format: "%.1f", r).replacingOccurrences(of: ".", with: ",")
        }
        return String(format: "%.0f", r)
    }

    public static func formatDuration(_ hours: Double) -> String {
        let totalMin = max(1, Int((hours * 60.0).rounded()))
        let days = totalMin / (24 * 60)
        let remHours = (totalMin % (24 * 60)) / 60
        let mins = totalMin % 60
        if days > 0 { return remHours > 0 ? "\(days) д \(remHours) ч" : "\(days) д" }
        if remHours > 0 { return mins > 0 ? "\(remHours) ч \(mins) мин" : "\(remHours) ч" }
        return "\(mins) мин"
    }
}
