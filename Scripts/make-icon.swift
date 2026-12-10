// Renders Resources/AppIcon.icns. Run: swift Scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), inset = s * 0.1, rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    let blue = NSColor(calibratedRed: 0.25, green: 0.42, blue: 0.97, alpha: 1)
    blue.setFill() // flat fills keep the icon tiny
    shape.fill()
    // Everything below is drawn by hand, in units of the icon's width.
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.width) }

    // A big white shift arrow.
    let arrow = NSBezierPath()
    arrow.move(to: point(0.50, 0.80))
    for (x, y) in [(0.82, 0.48), (0.655, 0.48), (0.655, 0.22), (0.345, 0.22), (0.345, 0.48), (0.18, 0.48)] { arrow.line(to: point(x, y)) }
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = rect.width * 0.06
    NSColor.white.set()
    arrow.fill()
    arrow.stroke()

    // The command sign cut into it: a square whose sides run on into a loop at each corner.
    let side: CGFloat = 0.066, loop: CGFloat = 0.036, cx: CGFloat = 0.50, cy: CGFloat = 0.385
    let command = NSBezierPath()
    for sign in [-1.0, 1.0] as [CGFloat] {
        let reach = side / 2 + loop
        command.move(to: point(cx + sign * side / 2, cy - reach)); command.line(to: point(cx + sign * side / 2, cy + reach))
        command.move(to: point(cx - reach, cy + sign * side / 2)); command.line(to: point(cx + reach, cy + sign * side / 2))
        for other in [-1.0, 1.0] as [CGFloat] {
            let c = point(cx + sign * reach, cy + other * reach), r = loop * rect.width
            command.appendOval(in: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
    }
    command.lineWidth = rect.width * 0.024
    blue.setStroke()
    command.stroke()
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
// Two sizes are enough; macOS scales the rest.
for (name, px) in [("icon_32x32", 32), ("icon_256x256@2x", 512)] {
    try render(px).write(to: set.appendingPathComponent("\(name).png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
