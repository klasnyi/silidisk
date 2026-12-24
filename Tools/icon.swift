import AppKit
import SwiftUI

// Draws the icon, a flash drive: swiftc Tools/icon.swift -o /tmp/icon && /tmp/icon Resources
// Writes Silidisk.icns; small sizes are drawn separately: larger, no glow, fewer details.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
    CGColor(colorSpace: sRGB, components: [16, 8, 0].map { Double(hex >> $0 & 255) / 255 } + [alpha])!
}
func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ corner: Double) -> CGPath {
    RoundedRectangle(cornerRadius: corner, style: .continuous).path(in: CGRect(x: x, y: y, width: width, height: height)).cgPath
}
func circle(_ x: Double, _ y: Double, _ r: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil) }

extension CGContext {
    /// From the top of the shape to its bottom.
    func fill(_ path: CGPath, _ colors: CGColor...) {
        saveGState()
        addPath(path)
        clip()
        let r = path.boundingBox
        let gradient = CGGradient(colorsSpace: sRGB, colors: (colors.count == 1 ? colors + colors : colors) as CFArray, locations: nil)!
        drawLinearGradient(gradient, start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.maxY), options: [])
        restoreGState()
    }
}

/// Everything is on a grid of 1024, y goes down.
func icon(_ pixels: Int) -> CGImage {
    let x = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = Double(pixels) / 1024, large = pixels > 64, dark = color(0x1B1E28), white = color(0xF4F7FF)
    x.translateBy(x: 0, y: Double(pixels))
    x.scaleBy(x: k, y: -k)

    let plate = box(100, 100, 824, 824, 185)
    x.saveGState()
    x.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 26 * k, color: color(0, 0.45))
    x.setFillColor(color(0x0F1117))
    x.addPath(plate)
    x.fillPath()
    x.restoreGState()
    x.fill(plate, color(0x3A4152), dark, color(0x0F1117))

    x.translateBy(x: 512, y: 512)
    x.rotate(by: .pi / 4)
    x.scaleBy(x: large ? 1 : 1.14, y: large ? 1 : 1.14)
    x.translateBy(x: -512, y: -512)
    x.fill(box(412, 176, 200, 190, 26), white)
    if pixels > 16 { for left in [452.0, 526] { x.fill(box(left, 224, 46, 56, 8), dark) } }
    x.saveGState()
    if large { x.setShadow(offset: .zero, blur: 60 * k, color: color(0x35B6F0, 0.75)) }
    x.beginTransparencyLayer(auxiliaryInfo: nil)
    x.fill(box(362, 330, 300, 510, 92), color(0x3DE0C2), color(0x2FB8F0), color(0x4C8DFF))
    x.endTransparencyLayer()
    x.restoreGState()
    x.fill(circle(512, 724, 62), white)
    if pixels > 16 { x.fill(circle(512, 724, 30), dark) }
    return x.makeImage()!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("Silidisk.iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let name = "icon_\(points)x\(points)\(density == 2 ? "@2x" : "").png"
        try! NSBitmapImageRep(cgImage: icon(points * density)).representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("Silidisk.icns").path]
try! p.run()
p.waitUntilExit()
try! FileManager.default.removeItem(at: set)
exit(p.terminationStatus)
