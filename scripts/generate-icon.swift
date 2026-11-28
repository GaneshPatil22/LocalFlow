// Regenerates the app icon: swift scripts/generate-icon.swift /tmp/icon.png (renders at 2x; downscale to 1024 with sips).
import AppKit
let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
// macOS icon grid: 824pt body centred in 1024 canvas, continuous-ish corner radius.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
ctx.saveGState()
let shadow = NSShadow(); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.30); shadow.set()
NSColor.black.setFill(); path.fill()
ctx.restoreGState()
path.addClip()
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.36, green: 0.27, blue: 0.95, alpha: 1),
    NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.98, alpha: 1),
])!
gradient.draw(in: body, angle: -55)
// Soft top highlight
NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
    .draw(in: CGRect(x: 100, y: 512, width: 824, height: 412), angle: -90)
// Waveform bars
let heights: [CGFloat] = [0.28, 0.52, 0.78, 1.0, 0.72, 0.46, 0.26]
let barWidth: CGFloat = 58, gap: CGFloat = 34, maxH: CGFloat = 460
let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
var x = (size - total) / 2
NSColor.white.setFill()
for h in heights {
    let bh = maxH * h
    NSBezierPath(roundedRect: CGRect(x: x, y: (size - bh) / 2, width: barWidth, height: bh), xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
    x += barWidth + gap
}
image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
