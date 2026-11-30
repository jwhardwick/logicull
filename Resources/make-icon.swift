// Draws Logicull's app icon and writes Resources/AppIcon.icns.
// Run from the repo root:  swift Resources/make-icon.swift
// (An original drawing: Apple's license doesn't allow SF Symbols in app icons.)
import AppKit

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Draws in a 1024 × 1024 space, origin bottom left.
func draw(_ c: CGContext) {
    // Background, on Apple's icon grid (824 pt square with a soft shadow).
    let tile = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 186)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    c.addPath(tile); c.setFillColor(color(0x1F2937)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tile); c.clip()
    let gradient = CGGradient(colorsSpace: nil, colors: [color(0x3B4A63), color(0x151C28)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.restoreGState()

    // Thumb button, tucked behind the left side of the body.
    c.addPath(rounded(CGRect(x: 296, y: 420, width: 130, height: 190), 60))
    c.setFillColor(color(0x34D399)); c.fillPath()

    // Body
    let body = CGRect(x: 342, y: 222, width: 340, height: 580)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: CGColor(gray: 0, alpha: 0.4))
    c.addPath(rounded(body, 170)); c.setFillColor(color(0xF8FAFC)); c.fillPath()
    c.restoreGState()

    // Split between the left and right buttons, and the scroll wheel
    c.setStrokeColor(color(0xB6C0CE)); c.setLineWidth(14); c.setLineCap(.butt)
    c.move(to: CGPoint(x: 512, y: 802)); c.addLine(to: CGPoint(x: 512, y: 560)); c.strokePath()
    c.move(to: CGPoint(x: 342, y: 560)); c.addLine(to: CGPoint(x: 682, y: 560)); c.strokePath()
    c.addPath(rounded(CGRect(x: 480, y: 618, width: 64, height: 116), 32))
    c.setFillColor(color(0x1F2937)); c.fillPath()
}

func png(_ size: Int) -> Data {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    draw(c)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("Logicull-\(getpid()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try png(points).write(to: set.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(points * 2).write(to: set.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(iconutil.terminationStatus)
