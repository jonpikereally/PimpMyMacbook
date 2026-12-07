import AppKit

/// The menu bar picture from Codex Usage: compact bars with a label under
/// each. Fill is the percentage used (green, orange from 50%, red from 80%);
/// the white line is how far through its window we are, so a fill ahead of the
/// line means usage is ahead of an even pace. Gray means the reading is stale;
/// a dash means no data.
enum UsageBars {
    struct Bar {
        var label: String
        var window: UsageWindow?
    }

    static func image(_ bars: [Bar], stale: Bool, now: Date = Date()) -> NSImage {
        let step: CGFloat = 58
        let width = CGFloat(max(1, bars.count)) * step - 12
        let image = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
            for (index, bar) in bars.enumerated() {
                let x = CGFloat(index) * step + 3
                let track = NSRect(x: x, y: 11, width: 40, height: 10)
                NSColor.labelColor.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3).fill()
                NSColor.labelColor.withAlphaComponent(0.65).setStroke()
                let outline = NSBezierPath(roundedRect: track.insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
                outline.lineWidth = 1
                outline.stroke()

                if let w = bar.window {
                    let value = Double(min(100, max(0, w.percent)))
                    let fill = NSRect(x: x + 2, y: 13, width: 36 * value / 100, height: 6)
                    let color: NSColor = stale ? .systemGray : value >= 80 ? .systemRed : value >= 50 ? .systemOrange : .systemGreen
                    color.setFill()
                    if fill.width > 0 {
                        NSBezierPath(roundedRect: fill, xRadius: min(1.5, fill.width / 2), yRadius: 1.5).fill()
                    }
                    if let position = w.elapsed(now) {
                        let mx = x + 2 + 36 * position
                        let marker = NSBezierPath()
                        marker.move(to: NSPoint(x: mx, y: 12))
                        marker.line(to: NSPoint(x: mx, y: 20))
                        NSColor.black.withAlphaComponent(0.8).setStroke()
                        marker.lineWidth = 3
                        marker.stroke()
                        NSColor.white.setStroke()
                        marker.lineWidth = 1
                        marker.stroke()
                    }
                } else {
                    let dash = NSBezierPath()
                    dash.move(to: NSPoint(x: x + 15, y: 16))
                    dash.line(to: NSPoint(x: x + 25, y: 16))
                    NSColor.secondaryLabelColor.setStroke()
                    dash.lineWidth = 1
                    dash.stroke()
                }

                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                    .foregroundColor: NSColor.labelColor,
                ]
                let label = bar.label as NSString
                let w = label.size(withAttributes: attributes).width
                label.draw(at: NSPoint(x: x + (40 - w) / 2, y: 0), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
