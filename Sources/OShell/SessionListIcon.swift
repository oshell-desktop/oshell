// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit
import OShellCore

/// Presentation only: session types and shared configuration stay unchanged.
enum SessionListIcon: Hashable {
    case parent, directory, linksDirectory, session(SessionKind, shortcut: Bool)

    var label: String {
        switch self {
        case .parent: return "上一级目录"
        case .directory: return "目录"
        case .linksDirectory: return "Links · 快捷链接目录"
        case .session(let kind, let shortcut):
            let title: String
            switch kind {
            case .ssh: title = "SSH · 远程终端"
            case .local: title = "本地终端"
            case .sftp: title = "SFTP · 安全文件传输"
            case .ftp: title = "FTP · 文件传输"
            }
            return shortcut ? "Link · 快捷引用 · " + title : title
        }
    }

    // Menus can outlive a system appearance change. Resolve their palette at
    // draw time rather than retaining the colors from menu construction.
    private static var menuImages = [SessionListIcon: NSImage]()
    func menuImage() -> NSImage {
        if let cached = Self.menuImages[self] { return cached }
        let size = NSSize(width: 26, height: 22)
        let icon = NSImage(size: size, flipped: false) { _ in
            let dark = NSAppearance.current.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let source = self.image(dark: dark)
            source.draw(at: NSPoint(x: floor((size.width - source.size.width) / 2), y: floor((size.height - source.size.height) / 2)), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        icon.cacheMode = .never
        icon.accessibilityDescription = label
        Self.menuImages[self] = icon
        return icon
    }

    private struct Key: Hashable { let style: SessionListIcon; let dark: Bool }
    // At most 22 images, independent of the number of profiles or reused rows.
    private static var images = [Key: NSImage]()
    func image(dark: Bool) -> NSImage {
        let key = Key(style: self, dark: dark)
        if let image = Self.images[key] { return image }
        let shortcutSource: SessionListIcon?
        switch self {
        case .session(let kind, true): shortcutSource = .session(kind, shortcut: false)
        case .linksDirectory: shortcutSource = .directory
        default: shortcutSource = nil
        }
        if let shortcutSource {
            let source = shortcutSource.image(dark: dark)
            let image = NSImage(size: NSSize(width: 24, height: 22), flipped: false) { _ in
                source.draw(at: NSPoint(x: 0, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
                let x: CGFloat = 13
                let badge = NSBezierPath(ovalIn: NSRect(x: x, y: 0, width: 11, height: 11))
                NSColor(srgbRed: 0.08, green: dark ? 0.68 : 0.56, blue: dark ? 0.62 : 0.52, alpha: 1).setFill(); badge.fill()
                NSColor(white: dark ? 0.12 : 1, alpha: 1).setStroke(); badge.lineWidth = 1.2; badge.stroke()
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: x + 5.5, yBy: 5.5); transform.rotate(byDegrees: 45); transform.concat()
                NSColor.white.setStroke()
                let chain = NSBezierPath(); chain.lineWidth = 1; chain.lineCapStyle = .round
                chain.move(to: NSPoint(x: -0.4, y: 1.5)); chain.line(to: NSPoint(x: -1.8, y: 1.5))
                chain.appendArc(withCenter: NSPoint(x: -1.8, y: 0), radius: 1.5, startAngle: 90, endAngle: 270)
                chain.line(to: NSPoint(x: -0.4, y: -1.5))
                chain.move(to: NSPoint(x: 0.4, y: -1.5)); chain.line(to: NSPoint(x: 1.8, y: -1.5))
                chain.appendArc(withCenter: NSPoint(x: 1.8, y: 0), radius: 1.5, startAngle: 270, endAngle: 90)
                chain.line(to: NSPoint(x: 0.4, y: 1.5))
                chain.move(to: NSPoint(x: -1.3, y: 0)); chain.line(to: NSPoint(x: 1.3, y: 0)); chain.stroke()
                NSGraphicsContext.restoreGraphicsState()
                return true
            }
            image.accessibilityDescription = label; Self.images[key] = image; return image
        }
        let rgb: (CGFloat, CGFloat, CGFloat)
        switch self {
        case .parent: rgb = dark ? (0.72, 0.75, 0.80) : (0.40, 0.43, 0.48)
        case .directory, .linksDirectory: rgb = dark ? (0.93, 0.75, 0.36) : (0.72, 0.49, 0.09)
        case .session(.ssh, _): rgb = dark ? (0.48, 0.71, 1.0) : (0.13, 0.39, 0.85)
        case .session(.local, _): rgb = dark ? (0.82, 0.68, 0.99) : (0.45, 0.22, 0.82)
        case .session(.sftp, _): rgb = dark ? (0.37, 0.89, 0.76) : (0.06, 0.54, 0.48)
        case .session(.ftp, _): rgb = dark ? (0.99, 0.71, 0.42) : (0.76, 0.34, 0.06)
        }
        let color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            color.setStroke(); color.setFill()
            func line(_ points: [(CGFloat, CGFloat)], width: CGFloat = 1.5) {
                let path = NSBezierPath(); path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round
                path.move(to: NSPoint(x: points[0].0, y: points[0].1))
                for (x, y) in points.dropFirst() { path.line(to: NSPoint(x: x, y: y)) }; path.stroke()
            }
            func glyphTile() {
                let tile = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 18, height: 18), xRadius: 5, yRadius: 5)
                color.withAlphaComponent(dark ? 0.16 : 0.10).setFill(); tile.fill()
                let border = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.5, width: 17, height: 17), xRadius: 4.5, yRadius: 4.5)
                color.withAlphaComponent(dark ? 0.32 : 0.22).setStroke(); border.lineWidth = 1; border.stroke()
                color.setStroke(); color.setFill()
            }
            switch self {
            case .parent:
                line([(15.5, 5.5), (15.5, 11), (4.5, 11)]); line([(8, 14.5), (4.5, 11), (8, 7.5)])
            case .directory, .linksDirectory:
                let body = NSBezierPath()
                body.lineWidth = 1.35; body.lineJoinStyle = .round
                body.move(to: NSPoint(x: 2, y: 4))
                for (x, y): (CGFloat, CGFloat) in [(2, 16.5), (7.8, 16.5), (9.6, 14.5), (18, 14.5), (18, 4)] {
                    body.line(to: NSPoint(x: x, y: y))
                }
                body.close()
                color.withAlphaComponent(dark ? 0.22 : 0.14).setFill(); body.fill()
                color.setStroke(); body.stroke()
            case .session(.ssh, _):
                glyphTile()
                line([(6.2, 13.2), (9.8, 10), (6.2, 6.8)], width: 1.65)
                line([(11.2, 6.8), (14.4, 6.8)], width: 1.65)
            case .session(.sftp, _):
                glyphTile()
                line([(7.5, 6.2), (7.5, 13.8)], width: 1.55)
                line([(5.3, 11.5), (7.5, 13.8), (9.7, 11.5)], width: 1.55)
                line([(12.5, 13.8), (12.5, 6.2)], width: 1.55)
                line([(10.3, 8.5), (12.5, 6.2), (14.7, 8.5)], width: 1.55)
            case .session(.ftp, _):
                glyphTile()
                let box = NSBezierPath(roundedRect: NSRect(x: 5.5, y: 9.2, width: 9, height: 5), xRadius: 1.5, yRadius: 1.5)
                box.lineWidth = 1.45; box.stroke()
                line([(10, 9.2), (10, 6.2)], width: 1.45)
                line([(6, 6.2), (14, 6.2)], width: 1.45)
            case .session(.local, _):
                glyphTile()
                line([(6.2, 12.6), (9.2, 10), (6.2, 7.4)], width: 1.6)
                let cursor = NSBezierPath(roundedRect: NSRect(x: 11, y: 7, width: 3.2, height: 6), xRadius: 1, yRadius: 1)
                cursor.fill()
            }
            return true
        }
        image.accessibilityDescription = label
        Self.images[key] = image
        return image
    }
}

final class SessionListIconView: NSImageView {
    var style: SessionListIcon? { didSet { refresh() } }
    private func refresh() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        image = style?.image(dark: dark)
        setAccessibilityLabel(style?.label)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
}
