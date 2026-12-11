// Draws the app icon (a power symbol on a navy tile) into an .iconset folder.
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px), inset = s * 0.1
    let tile = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: tile.width * 0.225, cornerHeight: tile.width * 0.225, transform: nil))
    ctx.setFillColor(CGColor(srgbRed: 0.063, green: 0.133, blue: 0.227, alpha: 1))
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(srgbRed: 0.31, green: 0.70, blue: 0.91, alpha: 1))
    ctx.setLineWidth(tile.width * 0.085)
    ctx.setLineCap(.round)
    let c = CGPoint(x: s / 2, y: s / 2 - tile.width * 0.04), r = tile.width * 0.26
    ctx.addArc(center: c, radius: r, startAngle: .pi / 2 + 0.75, endAngle: .pi / 2 - 0.75, clockwise: false)
    ctx.strokePath()
    ctx.move(to: CGPoint(x: c.x, y: c.y + r * 1.25))
    ctx.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.15))
    ctx.strokePath()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
