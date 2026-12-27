// Draws the app icon: `swift tools/icon.swift OUT.png`. A folder made of characters, with a drop.
import AppKit
let n = 1024.0
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func rgb(_ h: Int, _ a: Double = 1) -> NSColor { NSColor(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: a) }
let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
NSGraphicsContext.saveGraphicsState()
let sh = NSShadow(); sh.shadowColor = rgb(0, 0.35); sh.shadowBlurRadius = 26; sh.shadowOffset = NSSize(width: 0, height: -12); sh.set()
rgb(0x141416).setFill(); plate.fill()
NSGraphicsContext.restoreGraphicsState()
plate.addClip()
NSGradient(starting: rgb(0x2A2A30), ending: rgb(0x0C0C0E))!.draw(in: plate, angle: -90)
// Folder outline and a drop punched out of it.
let f = NSBezierPath()
f.appendRoundedRect(NSRect(x: 236, y: 300, width: 552, height: 366), xRadius: 58, yRadius: 58)
let tab = NSBezierPath(roundedRect: NSRect(x: 236, y: 560, width: 240, height: 176), xRadius: 52, yRadius: 52)
let drop = NSBezierPath()
drop.move(to: NSPoint(x: 512, y: 610))
drop.curve(to: NSPoint(x: 596, y: 446), controlPoint1: NSPoint(x: 540, y: 560), controlPoint2: NSPoint(x: 596, y: 500))
drop.appendArc(withCenter: NSPoint(x: 512, y: 446), radius: 84, startAngle: 0, endAngle: 180, clockwise: true)
drop.curve(to: NSPoint(x: 512, y: 610), controlPoint1: NSPoint(x: 428, y: 500), controlPoint2: NSPoint(x: 484, y: 560))
drop.close()
rgb(0xA31621).setFill(); tab.fill()
NSGraphicsContext.saveGraphicsState()
f.addClip()
NSGradient(starting: rgb(0xFF6B63), ending: rgb(0xC81E2D))!.draw(in: f, angle: -90)
let ramp = Array(".:-=+*#%@")
let font = NSFont.monospacedSystemFont(ofSize: 30, weight: .bold)
for r in 0..<14 { for c in 0..<34 {
    let v = (sin(Double(c) * 0.38 + 0.6) + sin(Double(r) * 0.62 + Double(c) * 0.16) + 2) / 4
    let ch = String(ramp[min(8, Int(v * 9))])
    (ch as NSString).draw(at: NSPoint(x: 232 + Double(c) * 18.2, y: 640 - Double(r) * 28), withAttributes: [.font: font, .foregroundColor: rgb(0x5A0410, 0.30)])
} }
NSGraphicsContext.restoreGraphicsState()
rgb(0xFFF4F2).setFill(); drop.fill()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
