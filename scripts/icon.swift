// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit

// OShell brand (Concept A - Obsidian & Lava): anodized warm-flame outer rim,
// recessed dark bezel, deep obsidian terminal glass, minimal header dots and glowing cursor.
// Generate the iconset for both supported architectures from this single source.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
func color(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: alpha)
}
func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func strokeRounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, width: CGFloat, tint: NSColor) {
    let path = rounded(x + width / 2, y + width / 2, w - width, h - width, r)
    path.lineWidth = width; tint.setStroke(); path.stroke()
}
func stroke(_ points: [NSPoint], width: CGFloat, tint: NSColor) {
    let path = NSBezierPath(); path.move(to: points[0]); points.dropFirst().forEach { path.line(to: $0) }
    path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round; tint.setStroke(); path.stroke()
}
func drawLocalTerminal() {
    let bezel = rounded(88, 88, 848, 848, 190)
    NSGradient(starting: color(0x555D60), ending: color(0x272B2E))!.draw(in: bezel, angle: -90)
    let glass = rounded(109, 109, 806, 806, 170)
    NSGradient(starting: color(0x252A2D), ending: color(0x111416))!.draw(in: glass, angle: -90)
    stroke([NSPoint(x: 287, y: 664), NSPoint(x: 461, y: 513), NSPoint(x: 287, y: 362)],
           width: 70, tint: color(0xF1F4EF))
    color(0x8BE3A9).setFill()
    rounded(538, 348, 195, 62, 13).fill()
}

func drawMainBrandIcon() {
    // Anodized warm-flame outer shell
    let shell = rounded(104, 104, 816, 816, 196)
    NSGradient(starting: color(0xFFA764), ending: color(0xE8532E))!.draw(in: shell, angle: -90)
    strokeRounded(106, 106, 812, 812, 194, width: 6, tint: color(0xFFD2AD, alpha: 0.52))

    // Recessed obsidian bezel ring
    color(0x14171D).setFill()
    rounded(148, 148, 728, 728, 156).fill()

    // Deep obsidian terminal glass
    let screen = rounded(158, 158, 708, 708, 148)
    NSGradient(starting: color(0x262D38), ending: color(0x13171E))!.draw(in: screen, angle: -90)
    strokeRounded(160, 160, 704, 704, 146, width: 4, tint: color(0xFFFFFF, alpha: 0.08))

    // Subtle top terminal header band & micro window dots
    NSGraphicsContext.saveGraphicsState()
    screen.addClip()
    color(0xFFFFFF, alpha: 0.035).setFill(); NSRect(x: 158, y: 756, width: 708, height: 110).fill()
    color(0xFFFFFF, alpha: 0.06).setFill(); NSRect(x: 158, y: 754, width: 708, height: 3).fill()
    NSGraphicsContext.restoreGraphicsState()

    color(0xFF8550).setFill(); rounded(234, 796, 26, 26, 13).fill()
    color(0x525D6E).setFill(); rounded(280, 796, 26, 26, 13).fill(); rounded(326, 796, 26, 26, 13).fill()

    // Warm radial glow behind active cursor
    let glow = NSBezierPath(ovalIn: NSRect(x: 420, y: 220, width: 340, height: 240))
    NSGradient(starting: color(0xFF7B42, alpha: 0.18), ending: color(0xFF7B42, alpha: 0))?.draw(in: glow, relativeCenterPosition: .zero)

    // Crisp '>' chevron & flame cursor block
    stroke([NSPoint(x: 286, y: 590), NSPoint(x: 448, y: 452), NSPoint(x: 286, y: 314)], width: 74, tint: color(0xF8FAFC))
    let cursor = rounded(520, 282, 206, 68, 22)
    NSGradient(starting: color(0xFFA05C), ending: color(0xFF6B3D))!.draw(in: cursor, angle: -90)
}

func renderIcon(_ pixels: Int) -> NSBitmapImageRep {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let scale = NSAffineTransform(); scale.scale(by: CGFloat(pixels) / 1024); scale.concat()
    if CommandLine.arguments.contains("--local-terminal") {
        drawLocalTerminal()
    } else {
        drawMainBrandIcon()
    }
    NSGraphicsContext.restoreGraphicsState(); return image
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let bitmap = renderIcon(points * scale)
        let filename = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}
// Optional README asset, generated from exactly the same drawing as the app.
if CommandLine.arguments.count > 2 && CommandLine.arguments[2] != "--local-terminal" {
    let brand = URL(fileURLWithPath: CommandLine.arguments[2])
    try FileManager.default.createDirectory(at: brand, withIntermediateDirectories: true)
    try renderIcon(1024).representation(using: .png, properties: [:])!.write(to: brand.appendingPathComponent("OShell-icon.png"))
}
