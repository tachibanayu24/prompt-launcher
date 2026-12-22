// Generates Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    let inset: CGFloat = 100
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.white.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(srgbRed: 0.42, green: 0.36, blue: 0.98, alpha: 1),
                        NSColor(srgbRed: 0.16, green: 0.62, blue: 0.98, alpha: 1)])!
        .draw(in: shape, angle: -60)

    // Three lines of text, the middle one selected, with the cursor at its end.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    let left = rect.minX + 160
    let widths: [CGFloat] = [1, 0.6, 0.8]
    for i in 0..<3 {
        let cy = rect.midY + 180 - CGFloat(i) * 180
        let width = (rect.width - 320) * widths[i]
        if i == 1 {
            NSColor.white.withAlphaComponent(0.3).setFill()
            NSBezierPath(roundedRect: NSRect(x: left - 30, y: cy - 68, width: width + 60, height: 136), xRadius: 34, yRadius: 34).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: left + width + 52, y: cy - 92, width: 24, height: 184), xRadius: 12, yRadius: 12).fill()
        }
        NSColor.white.withAlphaComponent(i == 1 ? 1 : 0.55).setFill()
        NSBezierPath(roundedRect: NSRect(x: left, y: cy - 30, width: width, height: 60), xRadius: 30, yRadius: 30).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return true
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
try? fm.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! task.run()
task.waitUntilExit()
try? fm.createDirectory(atPath: "docs", withIntermediateDirectories: true)
let preview = URL(fileURLWithPath: "docs/icon.png")
try? fm.removeItem(at: preview)
try! fm.copyItem(at: iconset.appendingPathComponent("icon_128x128@2x.png"), to: preview)
print("Wrote Resources/AppIcon.icns and docs/icon.png")
