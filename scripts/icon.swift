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

func drawThemeIcon(_ theme: String, localTerminal: Bool) {
    switch (theme, localTerminal) {
    case ("carbon-signal", true):
        let bg = rounded(88, 88, 848, 848, 192)
        NSGradient(starting: color(0x353B42), ending: color(0x1E2227))!.draw(in: bg, angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 8, tint: color(0xFFFFFF, alpha: 0.18))
        color(0x14171B).setFill(); rounded(164, 164, 696, 696, 124).fill()
        strokeRounded(164, 164, 696, 696, 124, width: 4, tint: color(0xFFFFFF, alpha: 0.07))
        stroke([NSPoint(x: 312, y: 634), NSPoint(x: 460, y: 512), NSPoint(x: 312, y: 390)], width: 58, tint: color(0xDCE3EA))
        color(0x34D399).setFill(); rounded(522, 382, 188, 36, 18).fill()
    case ("carbon-signal", false):
        let bg = rounded(88, 88, 848, 848, 192)
        NSGradient(starting: color(0x22272E), ending: color(0x0C0F13))!.draw(in: bg, angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 8, tint: color(0xFFFFFF, alpha: 0.18))
        color(0x34D399, alpha: 0.9).setFill(); rounded(206, 798, 96, 16, 8).fill()
        color(0xFFFFFF, alpha: 0.14).setFill(); rounded(322, 798, 40, 16, 8).fill()
        color(0xFFFFFF, alpha: 0.06).setFill(); NSRect(x: 176, y: 736, width: 672, height: 4).fill()
        let glow = NSBezierPath(ovalIn: NSRect(x: 475, y: 262, width: 330, height: 180))
        NSGradient(starting: color(0x34D399, alpha: 0.22), ending: color(0x34D399, alpha: 0))?.draw(in: glow, relativeCenterPosition: .zero)
        stroke([NSPoint(x: 276, y: 608), NSPoint(x: 448, y: 476), NSPoint(x: 276, y: 344)], width: 76, tint: color(0xF1F5F9))
        NSGradient(starting: color(0x5EEAB5), ending: color(0x22B883))!.draw(in: rounded(528, 332, 212, 64, 22), angle: -90)
    case ("titanium-pulse", true):
        let bg = rounded(88, 88, 848, 848, 192)
        NSGradient(starting: color(0xEEF2F7), ending: color(0xCFD8E5))!.draw(in: bg, angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 8, tint: color(0xFFFFFF, alpha: 0.88))
        stroke([NSPoint(x: 294, y: 640), NSPoint(x: 452, y: 512), NSPoint(x: 294, y: 384)], width: 68, tint: color(0x18202C))
        color(0x3B7BF6).setFill(); rounded(528, 378, 194, 54, 18).fill()
    case ("titanium-pulse", false):
        NSGradient(starting: color(0x313B4B), ending: color(0x12161F))!.draw(in: rounded(88, 88, 848, 848, 192), angle: -45)
        strokeRounded(88, 88, 848, 848, 192, width: 8, tint: color(0xD7E5FF, alpha: 0.24))
        NSGradient(starting: color(0x1B212E), ending: color(0x0F131B))!.draw(in: rounded(148, 148, 728, 728, 136), angle: -90)
        strokeRounded(148, 148, 728, 728, 136, width: 4, tint: color(0xFFFFFF, alpha: 0.07))
        stroke([NSPoint(x: 248, y: 628), NSPoint(x: 396, y: 504), NSPoint(x: 248, y: 380)], width: 64, tint: color(0x4F8CFF, alpha: 0.28))
        stroke([NSPoint(x: 326, y: 628), NSPoint(x: 474, y: 504), NSPoint(x: 326, y: 380)], width: 72, tint: color(0xF4F7FC))
        NSGradient(starting: color(0x76AAFF), ending: color(0x3877F2))!.draw(in: rounded(574, 372, 118, 264, 34), angle: -90)
    case ("obsidian-amber", true):
        NSGradient(starting: color(0x2A2D33), ending: color(0x17191D))!.draw(in: rounded(88, 88, 848, 848, 192), angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 8, tint: color(0xFFFFFF, alpha: 0.16))
        stroke([NSPoint(x: 294, y: 636), NSPoint(x: 452, y: 512), NSPoint(x: 294, y: 388)], width: 66, tint: color(0xE8EAEE))
        color(0xF59E56).setFill(); rounded(530, 380, 186, 52, 18).fill()
    case ("obsidian-amber", false):
        NSGradient(starting: color(0xFFBE82), ending: color(0xC96428))!.draw(in: rounded(88, 88, 848, 848, 192), angle: -90)
        NSGradient(starting: color(0x22252B), ending: color(0x121418))!.draw(in: rounded(116, 116, 792, 792, 166), angle: -90)
        strokeRounded(116, 116, 792, 792, 166, width: 4, tint: color(0xFFFFFF, alpha: 0.09))
        color(0xF59E56).setFill(); rounded(204, 784, 36, 36, 18).fill()
        color(0xFFFFFF, alpha: 0.13).setFill(); rounded(260, 784, 36, 36, 18).fill()
        let glow = NSBezierPath(ovalIn: NSRect(x: 476, y: 276, width: 300, height: 176))
        NSGradient(starting: color(0xF59E56, alpha: 0.16), ending: color(0xF59E56, alpha: 0))?.draw(in: glow, relativeCenterPosition: .zero)
        stroke([NSPoint(x: 278, y: 614), NSPoint(x: 446, y: 480), NSPoint(x: 278, y: 346)], width: 76, tint: color(0xF8FAFC))
        NSGradient(starting: color(0xFFB778), ending: color(0xEC853B))!.draw(in: rounded(524, 336, 214, 64, 22), angle: -90)
    case ("alabaster-ink", true):
        NSGradient(starting: color(0xEAECE9), ending: color(0xDCDFD9))!.draw(in: rounded(88, 88, 848, 848, 192), angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 6, tint: color(0x1B1E23, alpha: 0.12))
        stroke([NSPoint(x: 298, y: 636), NSPoint(x: 452, y: 512), NSPoint(x: 298, y: 388)], width: 56, tint: color(0x1B1E23))
        color(0x1B1E23).setFill(); rounded(528, 380, 184, 40, 14).fill()
    case ("alabaster-ink", false):
        NSGradient(starting: color(0xFFFFFF), ending: color(0xECECE7))!.draw(in: rounded(88, 88, 848, 848, 192), angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 6, tint: color(0x1B1E23, alpha: 0.10))
        color(0x1B1E23, alpha: 0.08).setFill(); NSRect(x: 176, y: 754, width: 672, height: 4).fill()
        color(0xE5484D).setFill(); rounded(196, 804, 32, 32, 16).fill()
        color(0x1B1E23, alpha: 0.14).setFill(); rounded(252, 812, 110, 16, 8).fill()
        stroke([NSPoint(x: 276, y: 610), NSPoint(x: 448, y: 476), NSPoint(x: 276, y: 342)], width: 78, tint: color(0x171A1F))
        NSGradient(starting: color(0xF25A5F), ending: color(0xD63B40))!.draw(in: rounded(530, 332, 206, 64, 20), angle: -90)
    case ("nordic-slate", true):
        NSGradient(starting: color(0x28313D), ending: color(0x191F28))!.draw(in: rounded(88, 88, 848, 848, 192), angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 7, tint: color(0xA6C4D8, alpha: 0.18))
        color(0x56D4DD).setFill(); rounded(210, 346, 24, 332, 12).fill()
        stroke([NSPoint(x: 326, y: 628), NSPoint(x: 474, y: 512), NSPoint(x: 326, y: 396)], width: 64, tint: color(0xE3ECF5))
        color(0x56D4DD, alpha: 0.88).setFill(); rounded(544, 384, 176, 48, 16).fill()
    case ("nordic-slate", false):
        NSGradient(starting: color(0x252E3B), ending: color(0x141921))!.draw(in: rounded(88, 88, 848, 848, 192), angle: -90)
        strokeRounded(88, 88, 848, 848, 192, width: 8, tint: color(0xC8E8F0, alpha: 0.24))
        color(0xD8E8F5, alpha: 0.08).setFill(); NSRect(x: 168, y: 746, width: 688, height: 4).fill()
        color(0xD8E8F5, alpha: 0.06).setFill(); NSRect(x: 510, y: 168, width: 4, height: 580).fill()
        color(0x56D4DD).setFill(); rounded(168, 742, 344, 10, 5).fill()
        stroke([NSPoint(x: 276, y: 604), NSPoint(x: 444, y: 476), NSPoint(x: 276, y: 348)], width: 74, tint: color(0xE9F1F8))
        NSGradient(starting: color(0x7CE8F0), ending: color(0x3BBCC7))!.draw(in: rounded(546, 338, 198, 62, 20), angle: -90)
    default:
        if localTerminal { drawLocalTerminal() } else { drawMainBrandIcon() }
    }
}

let selectedTheme: String = {
    if let index = CommandLine.arguments.firstIndex(of: "--theme"), CommandLine.arguments.indices.contains(index + 1) {
        return CommandLine.arguments[index + 1]
    }
    return "classic"
}()

func renderIcon(_ pixels: Int) -> NSBitmapImageRep {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let scale = NSAffineTransform(); scale.scale(by: CGFloat(pixels) / 1024); scale.concat()
    drawThemeIcon(selectedTheme, localTerminal: CommandLine.arguments.contains("--local-terminal"))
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
if CommandLine.arguments.count > 2 && !CommandLine.arguments[2].hasPrefix("--") {
    let brand = URL(fileURLWithPath: CommandLine.arguments[2])
    try FileManager.default.createDirectory(at: brand, withIntermediateDirectories: true)
    try renderIcon(1024).representation(using: .png, properties: [:])!.write(to: brand.appendingPathComponent("OShell-icon.png"))
}
