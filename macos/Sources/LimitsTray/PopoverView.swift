import AppKit
import LimitsTrayCore

final class PopoverView: NSView {
    static let panelWidth: CGFloat = 414
    private static let outerPad: CGFloat = 10
    private static let cardGap: CGFloat = 10
    private static let cardPadX: CGFloat = 14
    private static let baseRowHeight: CGFloat = 38
    private static let forecastExtraHeight: CGFloat = 34

    var codex: Snapshot?
    var anti: Snapshot?
    var options: Settings
    var history: BurnStore?
    var news: ResetNews?
    var newsFailed = false
    var offline = false
    var codexLiveFailed = false
    var codexAuthBlocked = false
    var loading = true
    var onOpenSource: (() -> Void)?

    private var sourceLinkRect: NSRect = .zero
    private var trackingArea: NSTrackingArea?

    init(options: Settings) {
        self.options = options
        super.init(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 154))
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    private func filteredAnti() -> Snapshot? {
        guard let anti = anti else { return nil }
        return Snapshot(
            at: anti.at,
            rows: anti.rows.filter { options.shouldShow($0) },
            account: anti.account,
            source: anti.source
        )
    }

    private func rowHeight(for row: Limit) -> CGFloat {
        Self.baseRowHeight + (options.showForecast && row.left != nil ? Self.forecastExtraHeight : 0)
    }

    private func quotaCardHeight(_ data: Snapshot?) -> CGFloat {
        guard let data = data else { return 70 }
        let rowsHeight = data.rows.reduce(CGFloat(0)) { $0 + rowHeight(for: $1) }
        return 66 + rowsHeight
    }

    private var newsCardHeight: CGFloat {
        news == nil ? 72 : 132
    }

    func preferredHeight() -> CGFloat {
        let filtered = filteredAnti()
        var height = Self.outerPad + quotaCardHeight(codex)
        if filtered?.rows.isEmpty != true {
            height += Self.cardGap + quotaCardHeight(filtered)
        }
        if options.resetNews {
            height += Self.cardGap + newsCardHeight
        }
        height += Self.outerPad
        return height
    }

    func updateLayout() {
        let height = preferredHeight()
        setFrameSize(NSSize(width: Self.panelWidth, height: height))
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !sourceLinkRect.isEmpty && sourceLinkRect.contains(point) {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !sourceLinkRect.isEmpty && sourceLinkRect.contains(point) {
            onOpenSource?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let now = Date()
        let isDark = options.theme != "light"

        let outerPath = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        (isDark
            ? NSColor(srgbRed: 11/255, green: 12/255, blue: 14/255, alpha: 0.98)
            : NSColor(srgbRed: 242/255, green: 243/255, blue: 245/255, alpha: 0.98)
        ).setFill()
        outerPath.fill()

        (isDark
            ? NSColor(srgbRed: 40/255, green: 42/255, blue: 46/255, alpha: 0.95)
            : NSColor(srgbRed: 215/255, green: 218/255, blue: 223/255, alpha: 0.95)
        ).setStroke()
        outerPath.lineWidth = 1
        outerPath.stroke()

        let titleFont = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
        let rowFont = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        let smallFont = NSFont.systemFont(ofSize: 12, weight: .regular)
        let metaFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        let colFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)

        let cardFill = isDark
            ? NSColor(srgbRed: 20/255, green: 21/255, blue: 23/255, alpha: 1)
            : NSColor(srgbRed: 255/255, green: 255/255, blue: 255/255, alpha: 1)
        let cardStroke = isDark
            ? NSColor(srgbRed: 38/255, green: 40/255, blue: 44/255, alpha: 1)
            : NSColor(srgbRed: 220/255, green: 223/255, blue: 228/255, alpha: 1)
        let dividerColor = isDark
            ? NSColor(srgbRed: 35/255, green: 37/255, blue: 41/255, alpha: 1)
            : NSColor(srgbRed: 230/255, green: 232/255, blue: 236/255, alpha: 1)
        let trackColor = isDark
            ? NSColor(srgbRed: 35/255, green: 37/255, blue: 41/255, alpha: 1)
            : NSColor(srgbRed: 230/255, green: 232/255, blue: 236/255, alpha: 1)
        let okBarColor = isDark
            ? NSColor(srgbRed: 123/255, green: 215/255, blue: 200/255, alpha: 1)
            : NSColor(srgbRed: 24/255, green: 134/255, blue: 118/255, alpha: 1)
        let lowBarColor = isDark
            ? NSColor(srgbRed: 245/255, green: 185/255, blue: 113/255, alpha: 1)
            : NSColor(srgbRed: 201/255, green: 110/255, blue: 12/255, alpha: 1)

        let white = isDark
            ? NSColor(srgbRed: 242/255, green: 243/255, blue: 245/255, alpha: 1)
            : NSColor(srgbRed: 18/255, green: 20/255, blue: 23/255, alpha: 1)
        let softWhite = isDark
            ? NSColor(srgbRed: 210/255, green: 213/255, blue: 218/255, alpha: 1)
            : NSColor(srgbRed: 46/255, green: 50/255, blue: 56/255, alpha: 1)
        let muted = isDark
            ? NSColor(srgbRed: 142/255, green: 146/255, blue: 153/255, alpha: 1)
            : NSColor(srgbRed: 95/255, green: 100/255, blue: 108/255, alpha: 1)
        let dim = isDark
            ? NSColor(srgbRed: 104/255, green: 108/255, blue: 115/255, alpha: 1)
            : NSColor(srgbRed: 120/255, green: 125/255, blue: 133/255, alpha: 1)
        let low = isDark
            ? NSColor(srgbRed: 245/255, green: 185/255, blue: 113/255, alpha: 1)
            : NSColor(srgbRed: 181/255, green: 94/255, blue: 4/255, alpha: 1)
        let linkColor = isDark
            ? NSColor(srgbRed: 123/255, green: 215/255, blue: 200/255, alpha: 1)
            : NSColor(srgbRed: 16/255, green: 112/255, blue: 99/255, alpha: 1)
        let okDotColor = isDark
            ? NSColor(srgbRed: 118/255, green: 214/255, blue: 152/255, alpha: 1)
            : NSColor(srgbRed: 24/255, green: 134/255, blue: 118/255, alpha: 1)
        let warnDotColor = isDark
            ? NSColor(srgbRed: 245/255, green: 203/255, blue: 92/255, alpha: 1)
            : NSColor(srgbRed: 181/255, green: 118/255, blue: 0/255, alpha: 1)
        let critDotColor = isDark
            ? NSColor(srgbRed: 242/255, green: 119/255, blue: 119/255, alpha: 1)
            : NSColor(srgbRed: 196/255, green: 49/255, blue: 49/255, alpha: 1)
        let unkDotColor = isDark
            ? NSColor(srgbRed: 158/255, green: 166/255, blue: 163/255, alpha: 1)
            : NSColor(srgbRed: 120/255, green: 125/255, blue: 133/255, alpha: 1)

        let cardW = Self.panelWidth - Self.outerPad * 2
        let leftX = Self.outerPad + Self.cardPadX
        let contentW = cardW - Self.cardPadX * 2
        var y = Self.outerPad
        sourceLinkRect = .zero

        func drawCard(y cardY: CGFloat, height cardH: CGFloat) {
            let rect = NSRect(x: Self.outerPad, y: cardY, width: cardW, height: cardH)
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            cardFill.setFill()
            path.fill()
            cardStroke.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        func drawText(
            _ text: String,
            x: CGFloat,
            y ty: CGFloat,
            width: CGFloat,
            height: CGFloat,
            color: NSColor,
            font: NSFont,
            alignRight: Bool = false,
            underline: Bool = false
        ) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignRight ? .right : .left
            paragraph.lineBreakMode = .byTruncatingTail
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
            if underline {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            let attrString = NSAttributedString(string: text, attributes: attrs)
            let textHeight = font.ascender - font.descender
            let rect = NSRect(x: x, y: ty + (height - textHeight) / 2, width: width, height: textHeight + 2)
            attrString.draw(in: rect)
        }

        func drawBar(x: CGFloat, y by: CGFloat, width bw: CGFloat, percent: Double?, expired: Bool) {
            let bh: CGFloat = 3.5
            let track = NSBezierPath(roundedRect: NSRect(x: x, y: by, width: bw, height: bh), xRadius: 2, yRadius: 2)
            trackColor.setFill()
            track.fill()
            guard !expired, let p = percent, p > 0 else { return }
            let clamped = CGFloat(min(100, max(0, p)))
            let fillW = max(4, bw * clamped / 100)
            let fill = NSBezierPath(roundedRect: NSRect(x: x, y: by, width: fillW, height: bh), xRadius: 2, yRadius: 2)
            (p < 20 ? lowBarColor : okBarColor).setFill()
            fill.fill()
        }

        func drawSection(title: String, sourceKey: String, data: Snapshot?, isOffline: Bool, failed: Bool = false) {
            let cardH = quotaCardHeight(data)
            drawCard(y: y, height: cardH)
            var cy = y + 10
            drawText(title, x: leftX, y: cy, width: 150, height: 22, color: white, font: titleFont)
            if let data = data {
                let isLogs = data.source == .fallbackLogs
                let isCache = isOffline || data.source == .cache
                let expiredAny = data.hasExpiredReset(now: now)
                let stale = isLogs || isCache || failed || expiredAny || now.timeIntervalSince(data.at) > 1800
                let stamp = DateFormatting.dayMonthTime(data.at)
                let badge = isLogs ? "Логи (не live) · \(stamp)"
                    : isCache ? "Кэш · \(stamp)"
                    : stale ? "Устарело · \(stamp)"
                    : data.source == .live ? "Live · \(stamp)"
                    : "Данные \(stamp)"
                drawText(badge, x: leftX + 140, y: cy, width: contentW - 140, height: 22, color: stale ? low : dim, font: metaFont, alignRight: true)
            }
            cy += 22

            guard let data = data else {
                let emptyText: String
                if loading {
                    emptyText = "Обновление…"
                } else if title == "Codex" && codexAuthBlocked {
                    emptyText = "Codex требует входа или недоступен"
                } else if title == "Codex" && codexLiveFailed {
                    emptyText = "Нет live-данных Codex"
                } else if title == "Codex" {
                    emptyText = "Нет данных в сеансах Codex"
                } else {
                    emptyText = "Откройте Antigravity для обновления"
                }
                drawText(emptyText, x: leftX, y: cy + 4, width: contentW, height: 24, color: muted, font: rowFont)
                y += cardH + Self.cardGap
                return
            }

            drawText("Лимит", x: leftX, y: cy, width: 132, height: 18, color: dim, font: colFont)
            drawText("Остаток", x: leftX + 136, y: cy, width: 52, height: 18, color: dim, font: colFont, alignRight: true)
            drawText("Сброс", x: leftX + 194, y: cy, width: 84, height: 18, color: dim, font: colFont, alignRight: true)
            drawText("Через", x: leftX + 284, y: cy, width: 82, height: 18, color: dim, font: colFont, alignRight: true)
            cy += 24

            for row in data.rows {
                let expired = (row.reset ?? .distantFuture) <= now
                let isLow = !expired && (row.left ?? 100) < 20
                drawText(row.name, x: leftX, y: cy, width: 132, height: 22, color: softWhite, font: rowFont)
                drawText(expired ? "—" : row.percentText, x: leftX + 136, y: cy, width: 52, height: 22, color: isLow ? low : white, font: boldFont, alignRight: true)
                drawText(row.resetDateText(), x: leftX + 194, y: cy, width: 84, height: 22, color: muted, font: smallFont, alignRight: true)
                drawText(row.countdownText(now: now), x: leftX + 284, y: cy, width: 82, height: 22, color: expired ? low : softWhite, font: smallFont, alignRight: true)
                drawBar(x: leftX, y: cy + 26, width: contentW, percent: row.left, expired: expired)
                if options.showForecast && row.left != nil, let history = history {
                    let disconnected = isOffline || failed || data.source != .live || data.isStale(now: now)
                    let forecast = (disconnected && !expired)
                        ? BurnForecast(
                            status: .unknown, ratePerHour: nil, runwayHours: nil,
                            projectedPct: nil, deficitHours: nil, isVolatile: false,
                            minRate: nil, maxRate: nil,
                            line1: data.source == .fallbackLogs ? "Данные из логов" : "Данные устарели",
                            line2: "Нет live-данных"
                        )
                        : history.evaluate(source: sourceKey, row: row, now: now)
                    let dotColor: NSColor
                    switch forecast.status {
                    case .ok: dotColor = okDotColor
                    case .warning: dotColor = warnDotColor
                    case .critical: dotColor = critDotColor
                    case .unknown: dotColor = unkDotColor
                    }
                    drawText(forecast.line1, x: leftX, y: cy + 33, width: contentW, height: 15, color: muted, font: metaFont)
                    let dotRect = NSRect(x: leftX, y: cy + 53, width: 7, height: 7)
                    dotColor.setFill()
                    NSBezierPath(ovalIn: dotRect).fill()
                    drawText(
                        forecast.line2,
                        x: leftX + 12,
                        y: cy + 49,
                        width: contentW - 12,
                        height: 15,
                        color: forecast.status == .critical ? critDotColor : softWhite,
                        font: metaFont
                    )
                }
                cy += rowHeight(for: row)
            }
            y += cardH + Self.cardGap
        }

        drawSection(title: "Codex", sourceKey: "codex", data: codex, isOffline: false, failed: codexLiveFailed)
        let filtered = filteredAnti()
        if filtered?.rows.isEmpty != true {
            drawSection(title: "Antigravity", sourceKey: "antigravity", data: filtered, isOffline: offline)
        }

        guard options.resetNews else { return }

        let cardH = newsCardHeight
        drawCard(y: y, height: cardH)
        var ny = y + 10
        drawText("Бонусные сбросы Codex", x: leftX, y: ny, width: 230, height: 24, color: white, font: titleFont)
        sourceLinkRect = NSRect(x: leftX + 236, y: ny, width: contentW - 236, height: 24)
        drawText("codex-reset.com", x: leftX + 236, y: ny, width: contentW - 236, height: 24, color: linkColor, font: smallFont, alignRight: true, underline: true)
        ny += 24

        guard let news = news else {
            drawText(newsFailed ? "Источник недоступен" : "Загрузка прогноза…", x: leftX, y: ny + 4, width: contentW, height: 24, color: muted, font: rowFont)
            return
        }

        let line = NSBezierPath()
        line.move(to: NSPoint(x: leftX, y: ny + 4))
        line.line(to: NSPoint(x: leftX + contentW, y: ny + 4))
        line.lineWidth = 1
        dividerColor.setStroke()
        line.stroke()
        ny += 10

        let newsStale = newsFailed || !news.isFresh(now: now)
        let statusTitle = newsStale ? "Кэш" : (news.isActive(now: now) ? "Возможный сброс" : "Анонсы")
        let statusValue = newsStale
            ? "Данные за \(DateFormatting.dayMonthTime(news.updated))"
            : news.schedule(now: now)
        drawText(statusTitle, x: leftX, y: ny, width: 140, height: 26, color: muted, font: rowFont)
        drawText(statusValue, x: leftX + 144, y: ny, width: contentW - 144, height: 26, color: (newsStale || news.isActive(now: now)) ? low : softWhite, font: smallFont, alignRight: true)
        ny += 26

        drawText("Прогноз", x: leftX, y: ny, width: 120, height: 26, color: muted, font: rowFont)
        if newsStale {
            drawText("Нет свежих данных", x: leftX + 144, y: ny, width: contentW - 144, height: 26, color: dim, font: smallFont, alignRight: true)
        } else {
            drawText("24 ч", x: leftX + 168, y: ny, width: 40, height: 26, color: dim, font: smallFont, alignRight: true)
            drawText("\(news.day)%", x: leftX + 210, y: ny, width: 42, height: 26, color: white, font: boldFont, alignRight: true)
            let sep = NSBezierPath()
            sep.move(to: NSPoint(x: leftX + 264, y: ny + 7))
            sep.line(to: NSPoint(x: leftX + 264, y: ny + 19))
            sep.lineWidth = 1
            dividerColor.setStroke()
            sep.stroke()
            drawText("48 ч", x: leftX + 276, y: ny, width: 40, height: 26, color: dim, font: smallFont, alignRight: true)
            drawText("\(news.twoDays)%", x: leftX + 318, y: ny, width: 48, height: 26, color: white, font: boldFont, alignRight: true)
        }
        ny += 26

        drawText("Последний сброс", x: leftX, y: ny, width: 160, height: 26, color: muted, font: rowFont)
        let lastText = news.last.map { DateFormatting.dayMonthTime($0) } ?? "Нет данных"
        drawText(lastText, x: leftX + 170, y: ny, width: contentW - 170, height: 26, color: softWhite, font: smallFont, alignRight: true)
    }
}
