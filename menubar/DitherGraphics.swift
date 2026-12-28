import AppKit

/// Authentic 4x4 Bayer ordered dithering matrix normalized to [0, 1).
private let bayer4x4: [[Double]] = [
    [ 0.0 / 16.0,  8.0 / 16.0,  2.0 / 16.0, 10.0 / 16.0],
    [12.0 / 16.0,  4.0 / 16.0, 14.0 / 16.0,  6.0 / 16.0],
    [ 3.0 / 16.0, 11.0 / 16.0,  1.0 / 16.0,  9.0 / 16.0],
    [15.0 / 16.0,  7.0 / 16.0, 13.0 / 16.0,  5.0 / 16.0]
]

/// Compact, high-contrast Bayer-dithered area sparkline view.
final class DitherGraphView: NSView {
    var values: [Double] = [] { didSet { needsDisplay = true } }
    var tintColor: NSColor = .systemBlue { didSet { needsDisplay = true } }
    var trackColor: NSColor = NSColor(white: 1.0, alpha: 0.08) { didSet { needsDisplay = true } }
    var gridColor: NSColor = NSColor(white: 1.0, alpha: 0.12) { didSet { needsDisplay = true } }
    var showGrid: Bool = false { didSet { needsDisplay = true } }
    var cellSize: CGFloat = 2.0 { didSet { needsDisplay = true } }
    var maxValue: Double = 100.0 { didSet { needsDisplay = true } }
    var autoScaleFloor: Double = 100.0 { didSet { needsDisplay = true } }
    var clipCornerRadius: CGFloat = 4.0 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width
        let h = bounds.height
        guard w > 8, h > 6 else { return }

        ctx.saveGState()
        let clipPath = CGPath(roundedRect: bounds, cornerWidth: clipCornerRadius, cornerHeight: clipCornerRadius, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        let dotR: CGFloat = showGrid ? 2.5 : 1.9
        let padLeft: CGFloat = 1.0
        let padRight: CGFloat = dotR + 2.5
        let padTop: CGFloat = showGrid ? 7.0 : 5.0
        let padBottom: CGFloat = 2.0
        let plotW = max(4.0, w - padLeft - padRight)
        let usableH = max(4.0, h - padTop - padBottom)

        // Subtle recessed dot-matrix grid for hero graph
        if showGrid {
            ctx.setFillColor(gridColor.cgColor)
            let rows = [0.25, 0.5, 0.75]
            for frac in rows {
                let gy = floor(padBottom + usableH * CGFloat(frac))
                var gx: CGFloat = 2
                while gx < w - 2 {
                    ctx.fill(CGRect(x: gx, y: gy, width: 1.5, height: 1.0))
                    gx += 6.0
                }
            }
        }

        guard !values.isEmpty else {
            ctx.restoreGState()
            return
        }

        // Dynamic ceiling when values are low so activity stays readable, never flat-lined
        let peak = values.max() ?? 0
        let ceiling = max(autoScaleFloor, min(maxValue, peak * 1.25))
        let safeCeiling = max(1.0, ceiling)
        let n = values.count

        func sampleAt(x: CGFloat) -> CGFloat {
            let clampedX = min(plotW, max(0.0, x - padLeft))
            if n == 1 {
                let norm = min(1.0, max(0.0, values[0] / safeCeiling))
                return padBottom + CGFloat(norm) * usableH
            }
            let t = Double(clampedX / max(1.0, plotW)) * Double(n - 1)
            let i0 = max(0, min(n - 1, Int(floor(t))))
            let i1 = min(n - 1, i0 + 1)
            let frac = t - Double(i0)
            let v = values[i0] * (1.0 - frac) + values[i1] * frac
            let norm = min(1.0, max(0.0, v / safeCeiling))
            return padBottom + CGFloat(norm) * usableH
        }

        // Bayer 4x4 ordered dither fill beneath the curve
        let step = max(1.5, cellSize)
        let endX = padLeft + plotW
        let cols = Int(ceil(endX / step))
        let rows = Int(ceil(h / step))
        let fillInk = tintColor.withAlphaComponent(showGrid ? 0.90 : 0.82).cgColor
        ctx.setFillColor(fillInk)

        for cx in 0..<cols {
            let px = CGFloat(cx) * step
            if px > endX { break }
            let curveY = sampleAt(x: px + step * 0.5)
            let maxRow = min(rows, Int(ceil(curveY / step)))
            guard maxRow > 0 else { continue }

            for cy in 0..<maxRow {
                let py = CGFloat(cy) * step
                if py > curveY { continue }
                let distFromRidge = max(0.0, Double(curveY - py) / Double(max(6.0, usableH)))
                let heightBoost = Double(curveY - padBottom) / Double(usableH)
                let intensity = max(0.08, min(0.95, (1.0 - distFromRidge * 0.88) * (0.55 + 0.45 * heightBoost)))
                let threshold = bayer4x4[cy & 3][cx & 3]
                if intensity > threshold {
                    ctx.fill(CGRect(x: px, y: py, width: step - 0.35, height: step - 0.35))
                }
            }
        }

        // Crisp top ridge line
        let ridge = CGMutablePath()
        let xSteps = max(2, Int(plotW / 2.0))
        for i in 0...xSteps {
            let x = padLeft + (CGFloat(i) / CGFloat(xSteps)) * plotW
            let y = sampleAt(x: x)
            if i == 0 {
                ridge.move(to: CGPoint(x: x, y: y))
            } else {
                ridge.addLine(to: CGPoint(x: x, y: y))
            }
        }
        ctx.addPath(ridge)
        ctx.setStrokeColor(tintColor.cgColor)
        ctx.setLineWidth(showGrid ? 1.5 : 1.25)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.strokePath()

        // Clean live terminal dot fully inset inside the graph bounds (never clips border)
        let endY = sampleAt(x: endX)
        ctx.setFillColor(tintColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: endX - dotR, y: endY - dotR, width: dotR * 2, height: dotR * 2))

        ctx.restoreGState()
    }
}

/// Compact per-app horizontal Bayer-dithered bar.
final class DitherBarView: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    var tintColor: NSColor = .systemBlue { didSet { needsDisplay = true } }
    var trackColor: NSColor = NSColor(white: 1.0, alpha: 0.08) { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 2 else { return }

        let cell: CGFloat = 2.0
        let cols = Int(floor(w / cell))
        let rows = max(1, Int(floor(h / cell)))
        let yOff = floor((h - CGFloat(rows) * cell) * 0.5)

        let clamped = min(1.0, max(0.0, fraction))
        let filledCols = clamped > 0.005 ? max(1, Int(round(Double(cols) * clamped))) : 0

        // Subtle track dots
        ctx.setFillColor(trackColor.cgColor)
        for cx in 0..<cols {
            for cy in 0..<rows {
                if (cx + cy) % 2 == 0 {
                    ctx.fill(CGRect(x: CGFloat(cx) * cell, y: yOff + CGFloat(cy) * cell, width: 1.35, height: 1.35))
                }
            }
        }

        guard filledCols > 0 else { return }
        ctx.setFillColor(tintColor.cgColor)
        for cx in 0..<filledCols {
            let progress = Double(cx) / Double(max(1, filledCols))
            let intensity = 0.98 - progress * 0.42
            for cy in 0..<rows {
                if intensity > bayer4x4[cy & 3][cx & 3] {
                    ctx.fill(CGRect(x: CGFloat(cx) * cell, y: yOff + CGFloat(cy) * cell, width: 1.65, height: 1.65))
                }
            }
        }
    }
}

/// Renders a crisp, compact live native macOS menu bar icon:
/// a 3-column Bayer-dithered CPU / RAM / GPU micro-graph inside a clean native template bezel.
enum MenuBarIconRenderer {
    static func render(cpu: Double, ram: Double, gpu: Double, activeMetric: ResourceMetric) -> NSImage {
        let size = NSSize(width: 28, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Clean macOS squircle bezel around the 3 live dithered columns
            let bezel = NSRect(x: 1.0, y: 2.0, width: 26.0, height: 14.0)
            let bezelPath = NSBezierPath(roundedRect: bezel, xRadius: 3.5, yRadius: 3.5)
            NSColor.black.withAlphaComponent(0.85).setStroke()
            bezelPath.lineWidth = 1.15
            bezelPath.stroke()

            let vals = [
                min(100.0, max(0.0, cpu)) / 100.0,
                min(100.0, max(0.0, ram)) / 100.0,
                min(100.0, max(0.0, gpu)) / 100.0
            ]

            let barW: CGFloat = 5.0
            let gap: CGFloat = 2.5
            let startX: CGFloat = 4.0
            let baseY: CGFloat = 4.0
            let maxBarH: CGFloat = 10.0

            for idx in 0..<3 {
                let x = startX + CGFloat(idx) * (barW + gap)
                let norm = vals[idx]
                let barH = max(1.5, CGFloat(norm) * maxBarH)

                let cols = Int(barW)
                let rows = Int(ceil(barH))
                let isFocus = (idx == activeMetric.rawValue)

                for rx in 0..<cols {
                    for ry in 0..<rows {
                        let fracY = Double(ry) / Double(max(1, rows))
                        let solidCap = (ry == rows - 1)
                        let intensity = solidCap ? 1.0 : (isFocus ? (0.95 - fracY * 0.25) : (0.78 - fracY * 0.35))
                        if solidCap || intensity > bayer4x4[ry & 3][rx & 3] {
                            ctx.setFillColor(NSColor.black.cgColor)
                            ctx.fill(CGRect(x: x + CGFloat(rx), y: baseY + CGFloat(ry), width: 1.0, height: 1.0))
                        }
                    }
                }
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}
