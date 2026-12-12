import AppKit
import QuartzCore

/// 53 Monday-first columns drawn in one view, with the date readout below the grid.
@MainActor
final class UsageHeatmapView: NSView {
    private let days: [(date: Date, count: Int)]
    private let offset: Int
    private let english: Bool
    private let accent: NSColor
    private let hasActivity: Bool
    private let summary: String
    private let dateFormat = DateFormatter()
    private let pitch: CGFloat = 9
    private let origin = NSPoint(x: 24, y: 17)
    private var hovered: Int? {
        didSet { if oldValue != hovered { needsDisplay = true } }
    }

    init(activity: UsageActivity, counts: [Int: Int], accent: NSColor, isEnglish: Bool) {
        days = activity.days(counts)
        offset = activity.firstWeekdayOffset
        english = isEnglish
        self.accent = accent
        let active = days.filter { $0.count > 0 }.count
        hasActivity = active > 0
        if !hasActivity {
            summary = isEnglish ? "Past year · Daily counts start with your next use" : "近一年 · 从下次使用起记录每日次数"
        } else {
            summary = isEnglish ? "Past year · \(active) active \(active == 1 ? "day" : "days")" : "近一年 · 活跃 \(active) 天"
        }
        super.init(frame: .zero)
        wantsLayer = true
        dateFormat.locale = Locale(identifier: isEnglish ? "en_US" : "zh_CN")
        dateFormat.setLocalizedDateFormatFromTemplate("yMMMdEEE")
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(summary)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 500, height: 102) }

    private func dayRect(_ index: Int) -> CGRect {
        CGRect(x: origin.x + CGFloat((index + offset) / 7) * pitch,
               y: origin.y + CGFloat((index + offset) % 7) * pitch,
               width: pitch - 2, height: pitch - 2)
    }

    func animateEntrance(reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        guard !reduceMotion, let layer, !bounds.isEmpty, let last = days.indices.last else { return }
        let today = dayRect(last)
        let ring = CAShapeLayer()
        ring.fillColor = nil
        ring.strokeColor = accent.cgColor
        ring.opacity = 0
        let grid = hasActivity ? nil : CALayer()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            grid?.removeFromSuperlayer()
            ring.removeFromSuperlayer()
        }
        if let grid {
            grid.frame = bounds
            layer.addSublayer(grid)
            ring.frame = today
            ring.path = CGPath(roundedRect: ring.bounds, cornerWidth: 2, cornerHeight: 2, transform: nil)
            ring.add(emptyWave(in: grid, last: last), forKey: "today")
        } else {
            // Keep all day fills readable. Only the gap around today's cell can light up.
            ring.frame = today.insetBy(dx: -1.25, dy: -1.25)
            ring.path = CGPath(roundedRect: ring.bounds, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0, 1, 0]
            pulse.keyTimes = [0, 0.32, 1]
            pulse.duration = 0.52
            pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            ring.add(pulse, forKey: "today")
        }
        layer.addSublayer(ring)
        CATransaction.commit()
    }

    /// Schedule the empty calendar's cell flashes and return the pulse for the last day.
    private func emptyWave(in grid: CALayer, last: Int) -> CAAnimationGroup {
        let columnStep = 0.013
        let waveWidth = 16
        let poolSize = waveWidth * 7
        let period = columnStep * Double(waveWidth)
        let peak = 0.29
        let start = grid.convertTime(CACurrentMediaTime(), from: nil)
        func onset(_ index: Int) -> CFTimeInterval {
            let (column, row) = (index + offset).quotientAndRemainder(dividingBy: 7)
            // Repeat the same stagger when a tile is reused, keeping each flash on the wave.
            let stagger = Double((column * 3 + row * 5) % 8) * 0.0045
            return start + Double(column) * columnStep + Double(row) * 0.004 + stagger
        }
        let tileSize = dayRect(last).size
        let expand = CABasicAnimation(keyPath: "transform.scale")
        expand.fromValue = 1
        expand.toValue = 2.1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.95
        fade.toValue = 0
        let pulse = CAAnimationGroup()
        expand.duration = 0.36
        fade.duration = expand.duration
        pulse.animations = [expand, fade]
        pulse.beginTime = onset(last) + period * peak
        pulse.duration = expand.duration
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let color = accent.blended(withFraction: 0.2, of: .white)?.cgColor ?? accent.cgColor
        for slot in 0..<poolSize {
            let points = stride(from: slot, to: days.count, by: poolSize).map { index in
                let rect = dayRect(index)
                return NSValue(point: NSPoint(x: rect.midX, y: rect.midY))
            }
            let tile = CALayer()
            tile.bounds.size = tileSize
            tile.cornerRadius = 1.5
            tile.backgroundColor = color
            tile.opacity = 0
            grid.addSublayer(tile)

            let positions = CAKeyframeAnimation(keyPath: "position")
            positions.calculationMode = .discrete
            positions.values = points
            positions.duration = Double(points.count) * period
            let flash = CAKeyframeAnimation(keyPath: "opacity")
            let strength = 0.62 + 0.1 * Double(slot % 4)
            flash.values = [0, strength, 0.38, 0, 0]
            flash.keyTimes = [0, NSNumber(value: peak), 0.54, 0.94, 1]
            flash.duration = period
            flash.repeatCount = Float(points.count)
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.32, 1.08, 0.92, 0.4, 0.4]
            scale.keyTimes = flash.keyTimes
            scale.duration = period
            scale.repeatCount = flash.repeatCount
            let twinkles = CAAnimationGroup()
            twinkles.animations = [positions, flash, scale]
            twinkles.duration = positions.duration
            twinkles.beginTime = onset(slot)
            tile.add(twinkles, forKey: "twinkles")
        }
        return pulse
    }

    func dayIndex(at point: NSPoint) -> Int? {
        let column = Int(floor((point.x - origin.x) / pitch))
        let row = Int(floor((point.y - origin.y) / pitch))
        let index = column * 7 + row - offset
        return (0..<7).contains(row) && days.indices.contains(index) ? index : nil
    }

    override func mouseMoved(with event: NSEvent) { hovered = dayIndex(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    private func detail(_ index: Int) -> String {
        let day = days[index]
        let text = day.count == 0
            ? (english ? "No recorded uses" : "暂无记录")
            : (english ? "\(day.count) \(day.count == 1 ? "use" : "uses")" : "使用 \(day.count) 次")
        return dateFormat.string(from: day.date) + " · " + text
    }

    override func draw(_ dirtyRect: NSRect) {
        let palette = [NSColor.labelColor.withAlphaComponent(0.085)] +
            [0.34, 0.55, 0.77, 1.0].map { accent.withAlphaComponent($0) }
        func label(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat = 10) {
            (text as NSString).draw(at: NSPoint(x: x, y: y),
                withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.secondaryLabelColor])
        }
        func square(_ x: CGFloat, _ y: CGFloat, level: Int, outline: Bool = false) {
            let rect = NSRect(x: x, y: y, width: pitch - 2, height: pitch - 2)
            palette[level].setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
            if outline {
                accent.setStroke()
                NSBezierPath(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5), xRadius: 2, yRadius: 2).stroke()
            }
        }

        let calendar = Calendar(identifier: .gregorian)
        let weekdays = english ? ["Mon", "Wed", "Fri", "Sun"] : ["一", "三", "五", "日"]
        for (row, title) in weekdays.enumerated() {
            label(title, x: english ? 0 : 4, y: origin.y + CGFloat(row * 2) * pitch - 2, size: 9)
        }
        for (i, day) in days.enumerated() {
            let rect = dayRect(i)
            if calendar.component(.day, from: day.date) == 1 {
                let month = calendar.component(.month, from: day.date)
                let title = english ? dateFormat.shortMonthSymbols[month - 1] : "\(month)月"
                label(title, x: min(rect.minX, bounds.width - 22), y: 0)
            }
            let level = [1, 3, 6, 10].filter { day.count >= $0 }.count
            square(rect.minX, rect.minY, level: level, outline: i == hovered || (hovered == nil && i == days.count - 1))
        }
        label(hovered.map(detail) ?? summary, x: 0, y: 88, size: 11)
        label(english ? "Less" : "少", x: english ? 394 : 406, y: 89)
        for level in palette.indices { square(424 + CGFloat(level) * pitch, 92, level: level) }
        label(english ? "More" : "多", x: 474, y: 89)
    }
}
