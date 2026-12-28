import AppKit
import LimitsTrayCore

final class PopoverView: NSView {
    static let panelWidth: CGFloat = 414
    private static let outerPad: CGFloat = 10
    private static let cardGap: CGFloat = 10
    private static let cardPadX: CGFloat = 14
    private static let rowHeight: CGFloat = 38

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

    private func quotaCardHeight(_ data: Snapshot?) -> CGFloat {
        guard let data = data else { return 70 }
        return 66 + CGFloat(data.rows.count) * Self.rowHeight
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
        let isDark: Bool
        switch options.theme {
        case "dark": isDark = true
        case "light": isDark = false
        default: isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }

        let outerPath = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        (isDark
            ? NSColor(srgbRed: 30/255, green: 33/255, blue: 32/255, alpha: 0.96)
            : NSColor(srgbRed: 236/255, green: 239/255, blue: 237/255, alpha: 0.97)
        ).setFill()
        outerPath.fill()

        (isDark
            ? NSColor(srgbRed: 60/255, green: 66/255, blue: 63/255, alpha: 0.85)
            : NSColor(srgbRed: 205/255, green: 214/255, blue: 210/255, alpha: 0.9)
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
            ? NSColor(srgbRed: 43/255, green: 47/255, blue: 45/255, alpha: 1)
            : NSColor(srgbRed: 255/255, green: 255/255, blue: 255/255, alpha: 1)
        let cardStroke = isDark
            ? NSColor(srgbRed: 58/255, green: 64/255, blue: 61/255, alpha: 1)
            : NSColor(srgbRed: 213/255, green: 221/255, blue: 217/255, alpha: 1)
        let dividerColor = isDark
            ? NSColor(srgbRed: 56/255, green: 61/255, blue: 59/255, alpha: 1)
            : NSColor(srgbRed: 226/255, green: 232/255, blue: 229/255, alpha: 1)
        let trackColor = isDark
            ? NSColor(srgbRed: 58/255, green: 64/255, blue: 61/255, alpha: 1)
            : NSColor(srgbRed: 226/255, green: 232/255, blue: 229/255, alpha: 1)
        let okBarColor = isDark
            ? NSColor(srgbRed: 147/255, green: 222/255, blue: 209/255, alpha: 1)
            : NSColor(srgbRed: 27/255, green: 138/255, blue: 122/255, alpha: 1)
        let lowBarColor = isDark
            ? NSColor(srgbRed: 255/255, green: 199/255, blue: 126/255, alpha: 1)
            : NSColor(srgbRed: 201/255, green: 110/255, blue: 12/255, alpha: 1)

        let white = isDark
            ? NSColor(srgbRed: 244/255, green: 246/255, blue: 245/255, alpha: 1)
            : NSColor(srgbRed: 26/255, green: 31/255, blue: 29/255, alpha: 1)
        let softWhite = isDark
            ? NSColor(srgbRed: 221/255, green: 227/255, blue: 225/255, alpha: 1)
            : NSColor(srgbRed: 50/255, green: 59/255, blue: 56/255, alpha: 1)
        let muted = isDark
            ? NSColor(srgbRed: 174/255, green: 184/255, blue: 181/255, alpha: 1)
            : NSColor(srgbRed: 91/255, green: 102/255, blue: 98/255, alpha: 1)
        let dim = isDark
            ? NSColor(srgbRed: 133/255, green: 145/255, blue: 141/255, alpha: 1)
            : NSColor(srgbRed: 113/255, green: 125/255, blue: 120/255, alpha: 1)
        let low = isDark
            ? NSColor(srgbRed: 255/255, green: 199/255, blue: 126/255, alpha: 1)
            : NSColor(srgbRed: 181/255, green: 94/255, blue: 4/255, alpha: 1)
        let linkColor = isDark
            ? NSColor(srgbRed: 147/255, green: 222/255, blue: 209/255, alpha: 1)
            : NSColor(srgbRed: 18/255, green: 116/255, blue: 103/255, alpha: 1)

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

        func drawSection(title: String, data: Snapshot?, isOffline: Bool) {
            let cardH = quotaCardHeight(data)
            drawCard(y: y, height: cardH)
            var cy = y + 10
            drawText(title, x: leftX, y: cy, width: 150, height: 22, color: white, font: titleFont)
            if let data = data {
                let stale = isOffline || data.isStale(now: now)
                let stamp = DateFormatting.dayMonthTime(data.at)
                let badge = isOffline ? "Кэш · \(stamp)" : (stale ? "Устарело · \(stamp)" : "Данные \(stamp)")
                drawText(badge, x: leftX + 140, y: cy, width: contentW - 140, height: 22, color: stale ? low : dim, font: metaFont, alignRight: true)
            }
            cy += 22

            guard let data = data else {
                let emptyText: String
                if loading {
                    emptyText = "Обновление…"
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
                cy += Self.rowHeight
            }
            y += cardH + Self.cardGap
        }

        drawSection(title: "Codex", data: codex, isOffline: false)
        let filtered = filteredAnti()
        if filtered?.rows.isEmpty != true {
            drawSection(title: "Antigravity", data: filtered, isOffline: offline)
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
