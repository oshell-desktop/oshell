// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit
import OShellCore

/// Presentation only: session types and shared configuration stay unchanged.
enum SessionListIcon: Hashable {
    case parent, directory, directoryExpanded, linksDirectory, linksDirectoryExpanded, session(SessionKind, shortcut: Bool)

    var label: String {
        switch self {
        case .parent: return "上一级目录"
        case .directory: return "目录（已折叠）"
        case .directoryExpanded: return "目录（已展开）"
        case .linksDirectory, .linksDirectoryExpanded: return "Links · 快捷链接目录"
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

    private struct Key: Hashable { let style: SessionListIcon; let dark: Bool; let theme: WorkspaceVisualTheme }
    private static var images = [Key: NSImage]()
    func image(dark: Bool, theme: WorkspaceVisualTheme = WorkspaceVisualThemePreferences.current) -> NSImage {
        let key = Key(style: self, dark: dark, theme: theme)
        if let image = Self.images[key] { return image }
        let isLinksFolder = self == .linksDirectory || self == .linksDirectoryExpanded
        if case .session(let kind, true) = self {
            let source = SessionListIcon.session(kind, shortcut: false).image(dark: dark, theme: theme)
            let image = NSImage(size: NSSize(width: 24, height: 22), flipped: false) { _ in
                source.draw(at: NSPoint(x: 0, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
                Self.drawLinkChainBadge(x: 13, dark: dark, theme: theme)
                return true
            }
            image.accessibilityDescription = label; Self.images[key] = image; return image
        }
        if isLinksFolder {
            let baseFolder = (self == .linksDirectoryExpanded ? SessionListIcon.directoryExpanded : .directory)
            let folderGlyph = baseFolder.renderedFolderImage(color: theme == .classic ? theme.directoryFolderColor(dark: dark) : theme.linksDirectoryColor(dark: dark), dark: dark)
            let image = NSImage(size: NSSize(width: 24, height: 22), flipped: false) { _ in
                folderGlyph.draw(at: NSPoint(x: 0, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
                Self.drawLinkChainBadge(x: 13, dark: dark, theme: theme)
                return true
            }
            image.accessibilityDescription = label; Self.images[key] = image; return image
        }
        let color: NSColor
        switch self {
        case .parent:
            color = dark ? NSColor(srgbRed: 0.72, green: 0.75, blue: 0.80, alpha: 1) : NSColor(srgbRed: 0.40, green: 0.43, blue: 0.48, alpha: 1)
        case .directory, .directoryExpanded, .linksDirectory, .linksDirectoryExpanded:
            color = theme.directoryFolderColor(dark: dark)
        case .session(.ssh, _):
            color = dark ? NSColor(srgbRed: 0.48, green: 0.71, blue: 1.0, alpha: 1) : NSColor(srgbRed: 0.13, green: 0.39, blue: 0.85, alpha: 1)
        case .session(.local, _):
            color = dark ? NSColor(srgbRed: 0.82, green: 0.68, blue: 0.99, alpha: 1) : NSColor(srgbRed: 0.45, green: 0.22, blue: 0.82, alpha: 1)
        case .session(.sftp, _):
            color = dark ? NSColor(srgbRed: 0.37, green: 0.89, blue: 0.76, alpha: 1) : NSColor(srgbRed: 0.06, green: 0.54, blue: 0.48, alpha: 1)
        case .session(.ftp, _):
            color = dark ? NSColor(srgbRed: 0.99, green: 0.71, blue: 0.42, alpha: 1) : NSColor(srgbRed: 0.76, green: 0.34, blue: 0.06, alpha: 1)
        }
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
                color.withAlphaComponent(dark ? 0.24 : 0.16).setFill(); body.fill()
                color.setStroke(); body.stroke()
            case .directoryExpanded, .linksDirectoryExpanded:
                // Open folder: recessed back tab + angled open front flap
                let back = NSBezierPath()
                back.lineWidth = 1.3; back.lineJoinStyle = .round
                back.move(to: NSPoint(x: 2, y: 5))
                for (x, y): (CGFloat, CGFloat) in [(2, 16.5), (7.6, 16.5), (9.4, 14.6), (16.8, 14.6), (16.8, 12.2)] {
                    back.line(to: NSPoint(x: x, y: y))
                }
                color.withAlphaComponent(dark ? 0.16 : 0.10).setFill(); back.fill()
                color.setStroke(); back.stroke()

                let flap = NSBezierPath()
                flap.lineWidth = 1.35; flap.lineJoinStyle = .round
                flap.move(to: NSPoint(x: 2.2, y: 4.2))
                for (x, y): (CGFloat, CGFloat) in [(4.2, 11.8), (18.4, 11.8), (16.4, 4.2)] {
                    flap.line(to: NSPoint(x: x, y: y))
                }
                flap.close()
                color.withAlphaComponent(dark ? 0.34 : 0.24).setFill(); flap.fill()
                color.setStroke(); flap.stroke()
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

    private static func drawLinkChainBadge(x: CGFloat, dark: Bool, theme: WorkspaceVisualTheme) {
        let badge = NSBezierPath(ovalIn: NSRect(x: x, y: 0, width: 11, height: 11))
        let fill = theme == .carbonSignal
            ? NSColor(srgbRed: 0.10, green: dark ? 0.66 : 0.56, blue: dark ? 0.48 : 0.40, alpha: 1)
            : NSColor(srgbRed: 0.08, green: dark ? 0.68 : 0.56, blue: dark ? 0.62 : 0.52, alpha: 1)
        fill.setFill(); badge.fill()
        NSColor(white: dark ? 0.10 : 1, alpha: 1).setStroke(); badge.lineWidth = 1.2; badge.stroke()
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
    }

    private func renderedFolderImage(color: NSColor, dark: Bool) -> NSImage {
        let expanded = (self == .directoryExpanded || self == .linksDirectoryExpanded)
        return NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            color.setStroke(); color.setFill()
            if !expanded {
                let body = NSBezierPath()
                body.lineWidth = 1.35; body.lineJoinStyle = .round
                body.move(to: NSPoint(x: 2, y: 4))
                for (x, y): (CGFloat, CGFloat) in [(2, 16.5), (7.8, 16.5), (9.6, 14.5), (18, 14.5), (18, 4)] {
                    body.line(to: NSPoint(x: x, y: y))
                }
                body.close()
                color.withAlphaComponent(dark ? 0.24 : 0.16).setFill(); body.fill()
                color.setStroke(); body.stroke()
            } else {
                let back = NSBezierPath()
                back.lineWidth = 1.3; back.lineJoinStyle = .round
                back.move(to: NSPoint(x: 2, y: 5))
                for (x, y): (CGFloat, CGFloat) in [(2, 16.5), (7.6, 16.5), (9.4, 14.6), (16.8, 14.6), (16.8, 12.2)] {
                    back.line(to: NSPoint(x: x, y: y))
                }
                color.withAlphaComponent(dark ? 0.16 : 0.10).setFill(); back.fill()
                color.setStroke(); back.stroke()
                let flap = NSBezierPath()
                flap.lineWidth = 1.35; flap.lineJoinStyle = .round
                flap.move(to: NSPoint(x: 2.2, y: 4.2))
                for (x, y): (CGFloat, CGFloat) in [(4.2, 11.8), (18.4, 11.8), (16.4, 4.2)] {
                    flap.line(to: NSPoint(x: x, y: y))
                }
                flap.close()
                color.withAlphaComponent(dark ? 0.34 : 0.24).setFill(); flap.fill()
                color.setStroke(); flap.stroke()
            }
            return true
        }
    }
}

final class SessionListIconView: NSImageView {
    var style: SessionListIcon? { didSet { refresh() } }
    func refresh() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        image = style?.image(dark: dark)
        setAccessibilityLabel(style?.label)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
}
