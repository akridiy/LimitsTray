import AppKit
import LimitsTrayCore

final class PopoverView: NSView {
    static let panelWidth: CGFloat = 414

    var codex: Snapshot?
    var anti: Snapshot?
    var options: Settings
    var news: ResetNews?
    var newsFailed = false
    var offline = false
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
        return Snapshot(at: anti.at, rows: anti.rows.filter { options.shouldShow($0) })
    }

    func preferredHeight() -> CGFloat {
        let filtered = filteredAnti()
        let rowCount = max(1, codex?.rows.count ?? 0) + (filtered?.rows.count ?? 1)
        let padding: CGFloat = (filtered?.rows.isEmpty == true) ? 46 : 90
        var height = padding + CGFloat(rowCount) * 32
        if options.resetNews {
            height += news == nil ? 76 : 140
        }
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

    override func draw(_ dirtyRect: NSRect) {
        let now = Date()
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16)
        NSColor(srgbRed: 43/255, green: 46/255, blue: 45/255, alpha: 0.96).setFill()
        bgPath.fill()

        NSColor(srgbRed: 74/255, green: 79/255, blue: 77/255, alpha: 0.8).setStroke()
        bgPath.lineWidth = 1
        bgPath.stroke()

        let regular = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        let semibold = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
        let white = NSColor(srgbRed: 246/255, green: 247/255, blue: 246/255, alpha: 1)
        let muted = NSColor(srgbRed: 193/255, green: 201/255, blue: 198/255, alpha: 1)
        let low = NSColor(srgbRed: 255/255, green: 199/255, blue: 126/255, alpha: 1)
        let linkColor = NSColor(srgbRed: 147/255, green: 222/255, blue: 209/255, alpha: 1)
        let dividerColor = NSColor(srgbRed: 74/255, green: 79/255, blue: 77/255, alpha: 1)

        var y: CGFloat = 8
        sourceLinkRect = .zero

        func drawText(
            _ text: String,
            x: CGFloat,
            width: CGFloat,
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
            let rect = NSRect(x: x, y: y + (30 - textHeight) / 2, width: width, height: textHeight + 2)
            attrString.draw(in: rect)
        }

        func drawDivider() {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 16, y: y + 7))
            path.line(to: NSPoint(x: Self.panelWidth - 16, y: y + 7))
            path.lineWidth = 1
            dividerColor.setStroke()
            path.stroke()
            y += 14
        }

        func drawSection(title: String, data: Snapshot?, isOffline: Bool) {
            drawText(title, x: 14, width: 140, color: white, font: semibold)
            if let data = data {
                let stale = isOffline || data.isStale(now: now)
                let label = isOffline ? "Кэш" : (stale ? "Устарело" : "Данные")
                drawText(
                    "\(label) \(DateFormatting.dayMonthTime(data.at))     Сброс через",
                    x: 140,
                    width: 260,
                    color: stale ? low : muted,
                    font: regular,
                    alignRight: true
                )
            }
            y += 30
            guard let data = data else {
                let emptyText: String
                if loading {
                    emptyText = "Обновление…"
                } else if title == "Codex" {
                    emptyText = "Нет данных в сеансах Codex"
                } else {
                    emptyText = "Откройте Antigravity для обновления"
                }
                drawText(emptyText, x: 14, width: 385, color: muted, font: regular)
                y += 32
                return
            }

            for row in data.rows {
                let expired = (row.reset ?? .distantFuture) <= now
                let percent = expired ? "—" : row.percentText
                let isLow = (row.left ?? 100) < 20
                drawText(row.name, x: 14, width: 151, color: white, font: regular)
                drawText(percent, x: 165, width: 52, color: isLow ? low : white, font: semibold, alignRight: true)
                drawText(row.when(now: now), x: 220, width: 180, color: muted, font: regular, alignRight: true)
                y += 32
            }
        }

        drawSection(title: "Codex", data: codex, isOffline: false)

        let filtered = filteredAnti()
        if filtered?.rows.isEmpty != true {
            drawDivider()
            drawSection(title: "Antigravity", data: filtered, isOffline: offline)
        }

        guard options.resetNews else { return }

        drawDivider()
        drawText("Бонусные сбросы Codex", x: 14, width: 250, color: white, font: semibold)
        sourceLinkRect = NSRect(x: 267, y: y, width: 133, height: 30)
        drawText("codex-reset.com", x: 267, width: 133, color: linkColor, font: regular, alignRight: true, underline: true)
        y += 30

        guard let news = news else {
            drawText(newsFailed ? "Источник недоступен" : "Загрузка прогноза…", x: 14, width: 386, color: muted, font: regular)
            return
        }

        let stale = newsFailed || !news.isFresh(now: now)
        let statusTitle = stale ? "Кэш" : (news.isActive(now: now) ? "Возможный сброс" : "Анонсы")
        let statusValue = stale
            ? "Данные за \(DateFormatting.dayMonthTime(news.updated))"
            : news.schedule(now: now)
        drawText(statusTitle, x: 14, width: 151, color: muted, font: regular)
        drawText(statusValue, x: 165, width: 235, color: (stale || news.isActive(now: now)) ? low : white, font: regular, alignRight: true)
        y += 32

        drawText("Прогноз", x: 14, width: 140, color: muted, font: regular)
        let forecastText = stale ? "Нет свежих данных" : "24 ч   \(news.day)%      ·      48 ч   \(news.twoDays)%"
        drawText(forecastText, x: 140, width: 260, color: white, font: semibold, alignRight: true)
        y += 32

        drawText("Последний сброс", x: 14, width: 210, color: muted, font: regular)
        let lastText = news.last.map { DateFormatting.dayMonthTime($0) } ?? "Нет данных"
        drawText(lastText, x: 220, width: 180, color: white, font: regular, alignRight: true)
    }
}
