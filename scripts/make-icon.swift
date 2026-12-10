import AppKit
import Foundation
let output = URL(fileURLWithPath: CommandLine.arguments[1])
var icons: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 1024)
        transform.concat()
        let tile = NSBezierPath(roundedRect: NSRect(x: 32, y: 32, width: 960, height: 960), xRadius: 210, yRadius: 210)
        NSGradient(starting: NSColor(calibratedRed: 0.13, green: 0.30, blue: 0.70, alpha: 1), ending: NSColor(calibratedRed: 0.12, green: 0.64, blue: 0.78, alpha: 1))!.draw(in: tile, angle: 45)
        NSColor.white.setStroke()
        let lens = NSBezierPath(ovalIn: NSRect(x: 245, y: 365, width: 380, height: 380))
        lens.lineWidth = 68
        lens.stroke()
        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: 580, y: 410))
        handle.line(to: NSPoint(x: 765, y: 225))
        handle.lineWidth = 78
        handle.lineCapStyle = .round
        handle.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(size)@\(scale)x.png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(filename))
        icons.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": filename])
    }
}
let contents: [String: Any] = ["images": icons, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("Contents.json"))
