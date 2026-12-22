#!/usr/bin/env swift
import AppKit

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputIcns = URL(fileURLWithPath: args[1])
let tempIconset = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("Crisp_\(ProcessInfo.processInfo.processIdentifier).iconset")

try? FileManager.default.removeItem(at: tempIconset)
try FileManager.default.createDirectory(at: tempIconset, withIntermediateDirectories: true)

func drawIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }
    NSGraphicsContext.current = ctx

    let s = CGFloat(pixelSize)
    let pad = s * 0.095
    let bodyRect = NSRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = bodyRect.width * 0.225

    // macOS Big Sur+ squircle base gradient (deep obsidian -> rich midnight indigo)
    let squircle = NSBezierPath(roundedRect: bodyRect, xRadius: radius, yRadius: radius)
    let bgGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.07, green: 0.08, blue: 0.14, alpha: 1.0),
        NSColor(srgbRed: 0.14, green: 0.16, blue: 0.30, alpha: 1.0),
        NSColor(srgbRed: 0.22, green: 0.20, blue: 0.48, alpha: 1.0)
    ])
    bgGrad?.draw(in: squircle, angle: -55)

    // Subtle specular border
    NSColor(srgbRed: 0.56, green: 0.62, blue: 1.0, alpha: 0.35).setStroke()
    squircle.lineWidth = max(1.0, s * 0.012)
    squircle.stroke()

    // Back stacked card (representing history depth)
    let backCardRect = NSRect(
        x: s * 0.29,
        y: s * 0.24,
        width: s * 0.46,
        height: s * 0.48
    )
    let backCard = NSBezierPath(roundedRect: backCardRect, xRadius: s * 0.06, yRadius: s * 0.06)
    NSColor(srgbRed: 0.39, green: 0.40, blue: 0.95, alpha: 0.32).setFill()
    backCard.fill()

    // Foreground crisp glass card
    let frontRect = NSRect(
        x: s * 0.23,
        y: s * 0.29,
        width: s * 0.48,
        height: s * 0.48
    )
    let frontCard = NSBezierPath(roundedRect: frontRect, xRadius: s * 0.065, yRadius: s * 0.065)
    let cardGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.96, green: 0.97, blue: 1.0, alpha: 0.96),
        NSColor(srgbRed: 0.84, green: 0.88, blue: 0.99, alpha: 0.93)
    ])
    cardGrad?.draw(in: frontCard, angle: -90)

    // Crisp image preview frame inside card (solving blurry image previews!)
    let previewRect = NSRect(
        x: frontRect.minX + s * 0.055,
        y: frontRect.minY + s * 0.17,
        width: frontRect.width - s * 0.11,
        height: s * 0.22
    )
    let previewPath = NSBezierPath(roundedRect: previewRect, xRadius: s * 0.032, yRadius: s * 0.032)
    let accentGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.31, green: 0.27, blue: 0.90, alpha: 1.0),
        NSColor(srgbRed: 0.06, green: 0.71, blue: 0.85, alpha: 1.0)
    ])
    accentGrad?.draw(in: previewPath, angle: 35)

    // Mountain / sun focal geometry inside preview frame
    let sunCenter = NSPoint(x: previewRect.maxX - s * 0.085, y: previewRect.maxY - s * 0.065)
    let sunR = s * 0.026
    let sunPath = NSBezierPath(ovalIn: NSRect(x: sunCenter.x - sunR, y: sunCenter.y - sunR, width: sunR * 2, height: sunR * 2))
    NSColor.white.withAlphaComponent(0.92).setFill()
    sunPath.fill()

    // Crisp metadata lines below image preview
    let line1 = NSBezierPath(
        roundedRect: NSRect(x: previewRect.minX, y: frontRect.minY + s * 0.10, width: previewRect.width * 0.82, height: s * 0.028),
        xRadius: s * 0.014,
        yRadius: s * 0.014
    )
    NSColor(srgbRed: 0.18, green: 0.21, blue: 0.34, alpha: 0.85).setFill()
    line1.fill()

    let line2 = NSBezierPath(
        roundedRect: NSRect(x: previewRect.minX, y: frontRect.minY + s * 0.052, width: previewRect.width * 0.52, height: s * 0.024),
        xRadius: s * 0.012,
        yRadius: s * 0.012
    )
    NSColor(srgbRed: 0.39, green: 0.40, blue: 0.95, alpha: 0.75).setFill()
    line2.fill()

    // Electric speed spark badge at bottom-right
    let badgeR = s * 0.105
    let badgeRect = NSRect(x: s * 0.60, y: s * 0.21, width: badgeR * 2, height: badgeR * 2)
    let badgeCircle = NSBezierPath(ovalIn: badgeRect)
    NSColor(srgbRed: 0.35, green: 0.33, blue: 0.96, alpha: 1.0).setFill()
    badgeCircle.fill()
    NSColor.white.withAlphaComponent(0.9).setStroke()
    badgeCircle.lineWidth = max(1.0, s * 0.015)
    badgeCircle.stroke()

    let bolt = NSBezierPath()
    let cx = badgeRect.midX
    let cy = badgeRect.midY
    bolt.move(to: NSPoint(x: cx + s * 0.018, y: cy + s * 0.058))
    bolt.line(to: NSPoint(x: cx - s * 0.036, y: cy - s * 0.004))
    bolt.line(to: NSPoint(x: cx + s * 0.004, y: cy - s * 0.004))
    bolt.line(to: NSPoint(x: cx - s * 0.018, y: cy - s * 0.058))
    bolt.line(to: NSPoint(x: cx + s * 0.038, y: cy + s * 0.006))
    bolt.line(to: NSPoint(x: cx - s * 0.004, y: cy + s * 0.006))
    bolt.close()
    NSColor.white.setFill()
    bolt.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    guard let data = drawIcon(pixelSize: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: tempIconset.appendingPathComponent(filename))
}

try? FileManager.default.createDirectory(
    at: outputIcns.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tempIconset.path, "-o", outputIcns.path]
try proc.run()
proc.waitUntilExit()

try? FileManager.default.removeItem(at: tempIconset)
exit(proc.terminationStatus)
