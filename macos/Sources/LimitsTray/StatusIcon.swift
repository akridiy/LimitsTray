import AppKit
import LimitsTrayCore

enum StatusIcon {
    static func render(codex: Snapshot?, now: Date = Date(), stale: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 7.4
            let lineWidth: CGFloat = 1.55

            let isStale = stale || (codex?.isStale(now: now) ?? false)
            let trackColor = NSColor.black.withAlphaComponent(0.30)
            let arcColor = NSColor.black.withAlphaComponent(isStale ? 0.37 : 1.0)
            let diamondColor = NSColor.black.withAlphaComponent(isStale ? 0.25 : 0.45)

            func drawArc(index: Int, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
                let track = NSBezierPath()
                track.lineWidth = lineWidth
                track.lineCapStyle = .round
                track.appendArc(
                    withCenter: center,
                    radius: radius,
                    startAngle: startAngle,
                    endAngle: endAngle,
                    clockwise: clockwise
                )
                trackColor.setStroke()
                track.stroke()

                guard let rows = codex?.rows, index < rows.count else { return }
                let row = rows[index]
                guard let left = row.left, left > 0 else { return }
                if let reset = row.reset, reset <= now { return }

                let fraction = CGFloat(min(100, max(0, left)) / 100.0)
                let sweep: CGFloat
                if clockwise {
                    var delta = startAngle - endAngle
                    while delta < 0 { delta += 360 }
                    sweep = -delta * fraction
                } else {
                    var delta = endAngle - startAngle
                    while delta < 0 { delta += 360 }
                    sweep = delta * fraction
                }

                let active = NSBezierPath()
                active.lineWidth = lineWidth
                active.lineCapStyle = .round
                active.appendArc(
                    withCenter: center,
                    radius: radius,
                    startAngle: startAngle,
                    endAngle: startAngle + sweep,
                    clockwise: clockwise
                )
                arcColor.setStroke()
                active.stroke()
            }

            // Upper arc: 5-hour Codex quota (spans top-left 138° -> top-right 42° clockwise).
            drawArc(index: 0, startAngle: 138, endAngle: 42, clockwise: true)
            // Lower arc: weekly Codex quota (spans 169° -> 349° counter-clockwise through bottom).
            drawArc(index: 1, startAngle: 169, endAngle: 349, clockwise: false)

            // Center diamond accent.
            let d: CGFloat = 3.5
            let diamond = NSBezierPath()
            diamond.move(to: NSPoint(x: center.x, y: center.y + d))
            diamond.line(to: NSPoint(x: center.x + d, y: center.y))
            diamond.line(to: NSPoint(x: center.x, y: center.y - d))
            diamond.line(to: NSPoint(x: center.x - d, y: center.y))
            diamond.close()
            diamondColor.setFill()
            diamond.fill()

            return true
        }
        image.isTemplate = true
        return image
    }
}
