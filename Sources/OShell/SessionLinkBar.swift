// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

/// A single compact, horizontally scrolling row, independent of terminal tabs.
final class SessionLinkBar: NSView {
    typealias Target = SessionLinkItem
    static let pasteboardType = NSPasteboard.PasteboardType("app.oshell.quick-link")
    enum DropPosition: Equatable { case before(Target?), folder(String) }
    struct Entry {
        let target: Target
        let title: String
        let detail: String
        var kind: SessionKind? = nil
        var profileID: UUID? = nil
    }

    enum BarIconStyle: Hashable {
        case folder, session(SessionKind, shortcut: Bool)
        private struct CacheKey: Hashable {
            let style: BarIconStyle
            let dark: Bool
            let theme: WorkspaceVisualTheme
        }
        private static var cache = [CacheKey: NSImage]()

        func image(dark: Bool) -> NSImage {
            let theme = WorkspaceVisualThemePreferences.current
            let key = CacheKey(style: self, dark: dark, theme: theme)
            if let cached = Self.cache[key] { return cached }
            let symbol: String
            let pointSize: CGFloat
            let weight: NSFont.Weight
            let color: NSColor
            let isShortcut: Bool
            switch self {
            case .folder:
                symbol = "folder.fill"; pointSize = 11.5; weight = .medium
                if theme == .classic {
                    let rgb: (CGFloat, CGFloat, CGFloat) = dark ? (0.93, 0.75, 0.36) : (0.78, 0.51, 0.09)
                    color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
                } else {
                    color = theme.directoryFolderColor(dark: dark)
                }
                isShortcut = false
            case .session(.ssh, let shortcut):
                symbol = "terminal"; pointSize = 10.8; weight = .semibold
                let rgb: (CGFloat, CGFloat, CGFloat) = dark ? (0.48, 0.72, 1.00) : (0.13, 0.40, 0.86)
                color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
                isShortcut = shortcut
            case .session(.local, let shortcut):
                symbol = "apple.terminal"; pointSize = 11.5; weight = .medium
                let rgb: (CGFloat, CGFloat, CGFloat) = dark ? (0.82, 0.68, 0.99) : (0.45, 0.22, 0.82)
                color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
                isShortcut = shortcut
            case .session(.sftp, let shortcut):
                symbol = "arrow.up.arrow.down"; pointSize = 10.5; weight = .semibold
                let rgb: (CGFloat, CGFloat, CGFloat) = dark ? (0.37, 0.89, 0.76) : (0.06, 0.54, 0.48)
                color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
                isShortcut = shortcut
            case .session(.ftp, let shortcut):
                symbol = "externaldrive"; pointSize = 11.5; weight = .medium
                let rgb: (CGFloat, CGFloat, CGFloat) = dark ? (0.99, 0.71, 0.42) : (0.76, 0.34, 0.06)
                color = NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
                isShortcut = shortcut
            }
            let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)!
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
                .applying(.init(paletteColors: [color]))
            let glyph = base.withSymbolConfiguration(config) ?? base
            let canvasSize = NSSize(width: 16, height: 15)
            let resolved = NSImage(size: canvasSize, flipped: false) { _ in
                if isShortcut {
                    let glyphOrigin = NSPoint(
                        x: max(0, (13.5 - glyph.size.width) / 2),
                        y: max(1.2, 1.2 + (13.2 - glyph.size.height) / 2)
                    )
                    glyph.draw(at: glyphOrigin, from: .zero, operation: .sourceOver, fraction: 1)
                    let bx: CGFloat = 8.2, by: CGFloat = 0, bw: CGFloat = 7.6
                    let badge = NSBezierPath(ovalIn: NSRect(x: bx, y: by, width: bw, height: bw))
                    NSColor(srgbRed: 0.08, green: dark ? 0.68 : 0.56, blue: dark ? 0.62 : 0.52, alpha: 1).setFill()
                    badge.fill()
                    NSColor(white: dark ? 0.16 : 0.96, alpha: 1).setStroke()
                    badge.lineWidth = 1.0
                    badge.stroke()
                    NSGraphicsContext.saveGraphicsState()
                    let transform = NSAffineTransform()
                    transform.translateX(by: bx + bw / 2, yBy: by + bw / 2)
                    transform.rotate(byDegrees: 45)
                    transform.concat()
                    NSColor.white.setStroke()
                    let chain = NSBezierPath()
                    chain.lineWidth = 0.85
                    chain.lineCapStyle = .round
                    chain.move(to: NSPoint(x: -0.25, y: 1.0)); chain.line(to: NSPoint(x: -1.1, y: 1.0))
                    chain.appendArc(withCenter: NSPoint(x: -1.1, y: 0), radius: 1.0, startAngle: 90, endAngle: 270)
                    chain.line(to: NSPoint(x: -0.25, y: -1.0))
                    chain.move(to: NSPoint(x: 0.25, y: -1.0)); chain.line(to: NSPoint(x: 1.1, y: -1.0))
                    chain.appendArc(withCenter: NSPoint(x: 1.1, y: 0), radius: 1.0, startAngle: 270, endAngle: 90)
                    chain.line(to: NSPoint(x: 0.25, y: 1.0))
                    chain.move(to: NSPoint(x: -0.75, y: 0)); chain.line(to: NSPoint(x: 0.75, y: 0))
                    chain.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                } else {
                    let origin = NSPoint(
                        x: (canvasSize.width - glyph.size.width) / 2,
                        y: (canvasSize.height - glyph.size.height) / 2
                    )
                    glyph.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
                }
                return true
            }
            Self.cache[key] = resolved
            return resolved
        }
    }

    private final class AddLinkButton: NSButton {
        private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
        private var tracking: NSTrackingArea?
        func setHovered(_ hovered: Bool) { isHovered = isEnabled && hovered }
        override func updateTrackingAreas() {
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area); tracking = area; super.updateTrackingAreas()
        }
        override func mouseEntered(with event: NSEvent) { isHovered = isEnabled }
        override func mouseExited(with event: NSEvent) { isHovered = false }
        override var isEnabled: Bool { didSet { if !isEnabled { isHovered = false }; needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let theme = WorkspaceVisualThemePreferences.current
            let active = isEnabled && isHighlighted
            let hovered = isEnabled && isHovered
            let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1.5), xRadius: 5.5, yRadius: 5.5)
            if active || hovered {
                if theme == .classic {
                    NSColor.labelColor.withAlphaComponent(active ? (dark ? 0.14 : 0.10) : (dark ? 0.08 : 0.055)).setFill()
                    pill.fill()
                } else {
                    theme.accentColor.withAlphaComponent(active ? (dark ? 0.22 : 0.15) : (dark ? 0.12 : 0.08)).setFill()
                    pill.fill()
                    theme.accentColor.withAlphaComponent(active ? 0.42 : 0.24).setStroke()
                    pill.lineWidth = 0.75; pill.stroke()
                }
            } else if theme != .classic, let alt = theme.elevatedControlSurface(dark: dark) {
                alt.withAlphaComponent(isEnabled ? 0.85 : 0.45).setFill()
                pill.fill()
            }
            let alpha: CGFloat = !isEnabled ? 0.28 : (active || hovered ? 0.98 : 0.76)
            let tint = (theme != .classic && (active || hovered)) ? theme.readableAccentColor(dark: dark) : NSColor.labelColor.withAlphaComponent(alpha)
            let config = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .medium)
                .applying(.init(paletteColors: [tint]))
            guard let base = image, let symbol = base.withSymbolConfiguration(config) else { return }
            let rect = NSRect(
                x: (bounds.width - symbol.size.width) / 2,
                y: (bounds.height - symbol.size.height) / 2,
                width: symbol.size.width,
                height: symbol.size.height
            )
            symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    private final class OverflowPopUp: NSPopUpButton {
        var hasOverflow = false { didSet { if oldValue != hasOverflow { needsDisplay = true } } }
        var makeMenu: (() -> NSMenu?)?
        private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
        private var tracking: NSTrackingArea?
        func setHovered(_ hovered: Bool) { isHovered = hovered }
        override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }
        override func updateTrackingAreas() {
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area); tracking = area; super.updateTrackingAreas()
        }
        override func mouseEntered(with event: NSEvent) { isHovered = true }
        override func mouseExited(with event: NSEvent) { isHovered = false }
        override func draw(_ dirtyRect: NSRect) {
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let active = isHighlighted
            if active || isHovered {
                let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 1.5), xRadius: 6, yRadius: 6)
                NSColor.labelColor.withAlphaComponent(active ? (dark ? 0.14 : 0.10) : (dark ? 0.08 : 0.055)).setFill()
                pill.fill()
            }
            let symbolName = hasOverflow ? "chevron.right.2" : "chevron.down"
            let alpha: CGFloat = active || isHovered ? 0.95 : (hasOverflow ? 0.78 : 0.55)
            let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                .applying(.init(paletteColors: [NSColor.labelColor.withAlphaComponent(alpha)]))
            guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            let rect = NSRect(
                x: (bounds.width - symbol.size.width) / 2,
                y: (bounds.height - symbol.size.height) / 2,
                width: symbol.size.width,
                height: symbol.size.height
            )
            symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    final class ActiveFolderPopup {
        weak var bar: SessionLinkBar?
        weak var button: LinkButton?
        weak var menu: NSMenu?
        fileprivate weak var switchedButton: LinkButton?
        fileprivate var switchedScreenPoint: NSPoint?
    }
    private(set) static var activeFolderPopup: ActiveFolderPopup?

    final class LinkButton: NSButton, NSDraggingSource {
        static let leadingPadding: CGFloat = 7.5
        static let iconSlotWidth: CGFloat = 16
        static let iconSlotHeight: CGFloat = 15
        static let iconTextGap: CGFloat = 4.5
        static let linkTrailingPadding: CGFloat = 8
        static let folderTrailingReserved: CGFloat = 19

        weak var bar: SessionLinkBar?
        var generation = UUID()
        var destination: Target!
        var profileID: UUID?
        private(set) var iconStyle: BarIconStyle = .session(.ssh, shortcut: false)
        var hasLiveTab: Bool {
            guard WorkspaceVisualThemePreferences.current != .classic,
                  let id = profileID, let bar else { return false }
            return bar.activeProfileIDs.contains(id)
        }
        var clicked: (() -> Void)?, makeMenu: (() -> NSMenu?)?
        private(set) var isBarHovered = false { didSet { if oldValue != isBarHovered { needsDisplay = true } } }
        private(set) var isBarPressed = false { didSet { if oldValue != isBarPressed { needsDisplay = true } } }
        private(set) var isBarMenuOpen = false { didSet { if oldValue != isBarMenuOpen { needsDisplay = true } } }
        private var tracking: NSTrackingArea?

        func setMenuOpen(_ open: Bool) { isBarMenuOpen = open }
        func setHovered(_ hovered: Bool) { isBarHovered = hovered }
        fileprivate func applyIconStyle(_ style: BarIconStyle) { iconStyle = style }
        override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }
        override func updateTrackingAreas() {
            if let tracking { removeTrackingArea(tracking) }
            if enclosingMenuItem == nil {
                let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
                addTrackingArea(area); tracking = area
            }
            super.updateTrackingAreas()
        }
        override func mouseEntered(with event: NSEvent) { isBarHovered = true }
        override func mouseExited(with event: NSEvent) { isBarHovered = false }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { isBarHovered = false; isBarPressed = false; isBarMenuOpen = false }
        }
        fileprivate func closeMenu() {
            guard var menu = enclosingMenuItem?.menu else { return }
            while let parent = menu.supermenu { menu = parent }
            menu.cancelTrackingWithoutAnimation()
        }
        @objc func activate() { clicked?() }
        override func mouseDown(with event: NSEvent) {
            guard !event.modifierFlags.contains(.control), let window, destination != nil else { super.mouseDown(with: event); return }
            let start = event.locationInWindow
            isBarPressed = true
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                if next.type == .leftMouseUp {
                    isBarPressed = false
                    let local = convert(next.locationInWindow, from: nil)
                    if bounds.insetBy(dx: -2, dy: -2).contains(local) { clicked?() }
                    bar?.refreshHoverStates()
                    return
                }
                if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) < 5 { continue }
                isBarPressed = false
                bar?.beginLinkDrag(self, event: next); return
            }
            isBarPressed = false
            bar?.refreshHoverStates()
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .move : [] }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { bar?.endLinkDrag() }

        func barIconSlotRect(in rect: NSRect) -> NSRect {
            NSRect(
                x: rect.minX + Self.leadingPadding,
                y: rect.minY + (rect.height - Self.iconSlotHeight) / 2,
                width: Self.iconSlotWidth,
                height: Self.iconSlotHeight
            )
        }

        func barTitleRect(in rect: NSRect) -> NSRect {
            let isFolder: Bool
            if let destination, case .folder = destination { isFolder = true } else { isFolder = false }
            let labelFont = font ?? .systemFont(ofSize: 12)
            let textHeight = ceil((title as NSString).size(withAttributes: [.font: labelFont]).height)
            let textX = barIconSlotRect(in: rect).maxX + Self.iconTextGap
            let liveReserve: CGFloat = (!isFolder && hasLiveTab) ? 10 : 0
            let trailing = (isFolder ? Self.folderTrailingReserved : Self.linkTrailingPadding) + liveReserve
            return NSRect(
                x: textX,
                y: rect.minY + (rect.height - textHeight) / 2,
                width: max(0, rect.width - (textX - rect.minX) - trailing),
                height: textHeight
            )
        }

        func barChevronRect(in rect: NSRect) -> NSRect? {
            guard let destination, case .folder = destination else { return nil }
            let cx = rect.maxX - 9.5, cy = rect.midY + 0.25
            return NSRect(x: cx - 2.5, y: cy - 1.25, width: 5.0, height: 2.6)
        }

        fileprivate func renderDragPreview() -> NSImage {
            let size = bounds.size
            let preview = NSImage(size: size, flipped: true) { rect in
                let dark = self.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 1.5), xRadius: 6, yRadius: 6)
                NSColor.windowBackgroundColor.withAlphaComponent(0.95).setFill(); pill.fill()
                NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.08).setFill(); pill.fill()
                NSColor.separatorColor.withAlphaComponent(0.75).setStroke(); pill.lineWidth = 1; pill.stroke()
                self.drawBarContent(in: rect, dark: dark, emphasized: true)
                return true
            }
            return preview
        }

        private func drawBarContent(in rect: NSRect, dark: Bool, emphasized: Bool) {
            let slot = barIconSlotRect(in: rect)
            let icon = iconStyle.image(dark: dark)
            let iconRect = NSRect(
                x: slot.minX + (slot.width - icon.size.width) / 2,
                y: slot.minY + (slot.height - icon.size.height) / 2,
                width: icon.size.width,
                height: icon.size.height
            )
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: emphasized ? 1 : 0.94, respectFlipped: true, hints: nil)

            let labelFont = font ?? .systemFont(ofSize: 12)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let textRect = barTitleRect(in: rect)
            let textColor = NSColor.labelColor.withAlphaComponent(emphasized ? 1 : 0.90)
            (title as NSString).draw(in: textRect, withAttributes: [
                .font: labelFont,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ])

            if let chevronBounds = barChevronRect(in: rect) {
                let chevron = NSBezierPath()
                chevron.move(to: NSPoint(x: chevronBounds.minX, y: chevronBounds.minY))
                chevron.line(to: NSPoint(x: chevronBounds.midX, y: chevronBounds.maxY))
                chevron.line(to: NSPoint(x: chevronBounds.maxX, y: chevronBounds.minY))
                chevron.lineWidth = 1.25; chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round
                (emphasized ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor).setStroke()
                chevron.stroke()
            } else if hasLiveTab {
                let theme = WorkspaceVisualThemePreferences.current
                theme.statusConnectedColor(dark: dark).setFill()
                let dotRect = NSRect(x: rect.maxX - 11.5, y: rect.midY - 2.75, width: 5.5, height: 5.5)
                NSBezierPath(ovalIn: dotRect).fill()
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            if let item = enclosingMenuItem {
                if item.isHighlighted {
                    NSColor.selectedMenuItemColor.setFill()
                    NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5).fill()
                }
                let color: NSColor = item.isHighlighted ? .selectedMenuItemTextColor : .labelColor
                if let image {
                    let rect = NSRect(x: 11 + (26 - image.size.width) / 2, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height)
                    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                let font = font ?? NSFont.menuFont(ofSize: 0)
                let textHeight = (title as NSString).size(withAttributes: [.font: font]).height
                let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
                let rect = NSRect(x: 42, y: (bounds.height - textHeight) / 2, width: max(0, bounds.width - 54), height: textHeight)
                (title as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
                return
            }

            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let theme = WorkspaceVisualThemePreferences.current
            let active = isBarPressed || isHighlighted || isBarMenuOpen
            let pillRect = bounds.insetBy(dx: 0.5, dy: 1.5)
            let radius: CGFloat = theme.linkBarStyle == .softPills
                ? min(pillRect.height / 2, 10)
                : (theme.linkBarStyle == .compactOps ? 4.5 : 5.5)
            if active || isBarHovered {
                let pill = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
                let fillAlpha: CGFloat = active ? (dark ? 0.14 : 0.095) : (dark ? 0.08 : 0.055)
                if active && theme != .classic {
                    theme.accentColor.withAlphaComponent(dark ? 0.18 : 0.12).setFill()
                } else if !dark && theme == .alabasterInk {
                    NSColor.white.withAlphaComponent(0.92).setFill()
                } else {
                    NSColor.labelColor.withAlphaComponent(fillAlpha).setFill()
                }
                pill.fill()
                if active || (theme != .classic && isBarHovered) {
                    let borderColor: NSColor
                    if active {
                        borderColor = theme != .classic ? theme.accentColor.withAlphaComponent(dark ? 0.45 : 0.35) : NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.08)
                    } else {
                        borderColor = theme.accentColor.withAlphaComponent(dark ? 0.26 : 0.22)
                    }
                    borderColor.setStroke()
                    pill.lineWidth = theme != .classic ? 0.85 : 0.5
                    pill.stroke()
                }
            } else if theme.linkBarStyle == .softPills {
                let pill = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
                if let alt = theme.elevatedControlSurface(dark: dark) {
                    alt.withAlphaComponent(dark ? 0.72 : 0.85).setFill()
                } else {
                    NSColor.labelColor.withAlphaComponent(dark ? 0.055 : 0.04).setFill()
                }
                pill.fill()
                theme.dividerColor(dark: dark).setStroke()
                pill.lineWidth = 0.85
                pill.stroke()
            } else if theme.linkBarStyle == .paperStep && !dark {
                let pill = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
                NSColor.white.withAlphaComponent(0.58).setFill()
                pill.fill()
                WorkspaceVisualTheme.hex(0x1B1E23).withAlphaComponent(0.085).setStroke()
                pill.lineWidth = 0.75
                pill.stroke()
            } else if hasLiveTab && theme != .classic {
                let pill = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
                theme.accentColor.withAlphaComponent(dark ? 0.08 : 0.06).setFill()
                pill.fill()
                theme.accentColor.withAlphaComponent(dark ? 0.22 : 0.18).setStroke()
                pill.lineWidth = 0.75
                pill.stroke()
            }
            drawBarContent(in: bounds, dark: dark, emphasized: active || isBarHovered)
        }
    }

    private final class Canvas: NSView {
        weak var bar: SessionLinkBar?
        var makeMenu: (() -> NSMenu?)?
        override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }
        override func mouseDown(with event: NSEvent) {
            if !performWindowDragIfEligible(event) { super.mouseDown(with: event) }
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { bar?.updateDrop(sender) ?? [] }
        override func draggingExited(_ sender: NSDraggingInfo?) { bar?.clearDropIndicator() }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { bar?.performDrop(sender) ?? false }
        override func concludeDragOperation(_ sender: NSDraggingInfo?) { bar?.clearDropIndicator() }
        override func wantsPeriodicDraggingUpdates() -> Bool { true }
    }
    private final class DropIndicator: NSView {
        var folder = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            let theme = WorkspaceVisualThemePreferences.current
            let accent = theme == .classic ? NSColor.controlAccentColor : theme.accentColor
            if folder {
                let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
                accent.withAlphaComponent(0.18).setFill(); pill.fill()
                accent.withAlphaComponent(0.80).setStroke(); pill.lineWidth = 1; pill.stroke()
            } else {
                accent.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 1, yRadius: 1).fill()
            }
        }
    }
    private final class Scroll: NSScrollView {
        weak var bar: SessionLinkBar?
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if !performWindowDragIfEligible(event) { super.mouseDown(with: event) }
        }
        override func scrollWheel(with event: NSEvent) {
            guard let bar else { return }
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            guard delta != 0 else { return }
            bar.setScrollOffset(contentView.bounds.minX - delta * (event.hasPreciseScrollingDeltas ? 1 : 16))
            bar.refreshHoverStates()
        }
    }
    private final class HintLabel: NSTextField {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private let addControl = AddLinkButton()
    var addButton: NSButton { addControl }
    private let scroll = Scroll(), canvas = Canvas()
    private let all = OverflowPopUp(frame: .zero, pullsDown: true)
    private let hint = HintLabel(labelWithString: "点击左侧 + 添加当前会话，或在会话管理 /Links 中管理")
    private(set) var buttons = [LinkButton]()
    var activeProfileIDs = Set<UUID>() {
        didSet {
            if oldValue != activeProfileIDs {
                needsLayout = true
                buttons.forEach { $0.needsDisplay = true }
            }
        }
    }
    private(set) var contentWidth: CGFloat = 0
    private let indicator = DropIndicator()
    private var generation = UUID()
    private var activeDragSource: LinkButton?
    private var menuEndObserver: NSObjectProtocol?
    var canDrop: ((Target, DropPosition) -> Bool)?
    var onDrop: ((Target, DropPosition) -> Bool)?
    var onAdd: (() -> Void)?
    var onOpen: ((Target, NSView) -> Void)?
    var makeContextMenu: ((Target?) -> NSMenu?)?

    var maxScrollOffset: CGFloat {
        max(0, contentWidth - scroll.contentSize.width)
    }

    @discardableResult
    func setScrollOffset(_ proposed: CGFloat) -> CGFloat {
        let clamped = max(0, min(maxScrollOffset, proposed))
        if scroll.contentView.bounds.minX != clamped || scroll.contentView.bounds.minY != 0 {
            scroll.contentView.scroll(to: NSPoint(x: clamped, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        return clamped
    }

    private static func isOccluded(at screenPoint: NSPoint, above hostWindow: NSWindow) -> Bool {
        // Unlike orderedWindows, the application's on-screen z-order includes
        // nonactivating child panels. Stop at the window tracking this menu.
        for number in NSWindow.windowNumbers(options: []) ?? [] {
            if number.intValue == hostWindow.windowNumber { break }
            if let overlay = NSApp.window(withWindowNumber: number.intValue),
               overlay.isVisible, !overlay.ignoresMouseEvents, !overlay.className.contains("GlassEffect"),
               overlay.frame.contains(screenPoint) { return true }
        }
        return false
    }

    func refreshHoverStates(screenPoint: NSPoint? = nil) {
        guard let window, !isHiddenOrHasHiddenAncestor,
              (window.isKeyWindow || window.isMainWindow || Self.activeFolderPopup?.bar === self) else {
            addControl.setHovered(false)
            all.setHovered(false)
            buttons.forEach { $0.setHovered(false) }
            return
        }
        let point = screenPoint ?? NSEvent.mouseLocation
        if Self.isOccluded(at: point, above: window) {
            addControl.setHovered(false)
            all.setHovered(false)
            buttons.forEach { $0.setHovered(false) }
            return
        }
        let winPoint = window.convertPoint(fromScreen: point)
        let hit = window.frame.contains(point) ? window.contentView?.hitTest(winPoint) : nil
        addControl.setHovered(hit === addControl)
        all.setHovered(hit === all)
        for button in buttons {
            button.setHovered(hit === button)
        }
    }

    func presentFolderMenu(from view: NSView, initialFolder: String, buildMenu: (String) -> NSMenu) {
        guard let host = window, view.window === host else { return }
        guard let initialButton = view as? LinkButton else {
            _ = buildMenu(initialFolder).popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 2), in: view)
            refreshHoverStates()
            return
        }
        var nextFolderAndButton: (String, LinkButton)? = (initialFolder, initialButton)
        var lastPointer: NSPoint?
        while let (folder, button) = nextFolderAndButton {
            nextFolderAndButton = nil
            let menu = buildMenu(folder)
            let popup = ActiveFolderPopup()
            popup.bar = self
            popup.button = button
            popup.menu = menu
            Self.activeFolderPopup = popup
            button.setMenuOpen(true)
            refreshHoverStates(screenPoint: lastPointer)
            button.displayIfNeeded()

            _ = menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)

            if Self.activeFolderPopup === popup { Self.activeFolderPopup = nil }
            lastPointer = popup.switchedScreenPoint
            button.setMenuOpen(false)
            refreshHoverStates(screenPoint: lastPointer)
            button.displayIfNeeded()

            if let targetButton = popup.switchedButton,
               targetButton.window === host,
               let dest = targetButton.destination,
               case .folder(let nextFolder) = dest {
                nextFolderAndButton = (nextFolder, targetButton)
            }
        }
        refreshHoverStates(screenPoint: lastPointer)
    }

    static func handleMenuTrackingEvent(_ event: NSEvent) {
        guard let popup = activeFolderPopup, let bar = popup.bar, let barWindow = bar.window else { return }
        func resolvedScreenPoint(_ ev: NSEvent) -> NSPoint {
            if let evWin = ev.window { return evWin.convertPoint(toScreen: ev.locationInWindow) }
            if let matchedWin = NSApp.window(withWindowNumber: ev.windowNumber) {
                return matchedWin.convertPoint(toScreen: ev.locationInWindow)
            }
            return NSEvent.mouseLocation
        }
        switch event.type {
        case .mouseMoved, .leftMouseDragged:
            bar.refreshHoverStates(screenPoint: resolvedScreenPoint(event))
        case .leftMouseDown where !event.modifierFlags.contains(.control):
            guard event.windowNumber == barWindow.windowNumber,
                  event.window == nil || event.window === barWindow else {
                return
            }
            let screenPoint = resolvedScreenPoint(event)
            guard !isOccluded(at: screenPoint, above: barWindow),
                  barWindow.frame.contains(screenPoint) else {
                return
            }
            let winPoint = barWindow.convertPoint(fromScreen: screenPoint)
            guard let hit = barWindow.contentView?.hitTest(winPoint), hit.isDescendant(of: bar) else { return }
            if let other = hit as? LinkButton, other.bar === bar, other !== popup.button {
                if let dest = other.destination, case .folder = dest {
                    popup.switchedButton = other
                    popup.switchedScreenPoint = screenPoint
                    popup.menu?.cancelTrackingWithoutAnimation()
                } else {
                    popup.switchedScreenPoint = screenPoint
                }
            } else if hit === bar.addControl || hit === bar.all {
                popup.switchedScreenPoint = screenPoint
            }
        default:
            break
        }
    }

    static func dragPreviewOrigin(in sourceBounds: NSRect, previewSize: NSSize, pointer: NSPoint, fromMenu: Bool) -> NSPoint {
        guard fromMenu else { return .zero }
        let maxX = max(0, sourceBounds.width - previewSize.width)
        let x = min(max(0, pointer.x - previewSize.width * 0.5), maxX)
        let y = (sourceBounds.height - previewSize.height) * 0.5
        return NSPoint(x: round(x), y: round(y))
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = true
        scroll.bar = self
        scroll.drawsBackground = false; scroll.hasHorizontalScroller = false; scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .none; scroll.verticalScrollElasticity = .none; scroll.documentView = canvas
        canvas.bar = self; canvas.registerForDraggedTypes([Self.pasteboardType])
        canvas.makeMenu = { [weak self] in self?.makeContextMenu?(nil) }
        addControl.title = ""; addControl.image = Self.addLinkImage(); addControl.imagePosition = .imageOnly
        addControl.imageScaling = .scaleProportionallyDown; addControl.isBordered = false; addControl.isEnabled = false
        addControl.toolTip = "添加到链接栏（请先选择会话标签）"
        addControl.setAccessibilityLabel("添加当前会话到链接栏")
        addControl.target = self; addControl.action = #selector(addCurrentSession)
        hint.font = .systemFont(ofSize: 11); hint.textColor = .tertiaryLabelColor
        all.isBordered = false; all.toolTip = "所有快捷链接"; all.setAccessibilityLabel("所有快捷链接")
        all.makeMenu = { [weak self] in self?.makeContextMenu?(nil) }
        addSubview(addControl); addSubview(scroll); addSubview(all); canvas.addSubview(hint)
        menuEndObserver = NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshHoverStates() }
        }
    }
    deinit {
        if let menuEndObserver { NotificationCenter.default.removeObserver(menuEndObserver) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if !performWindowDragIfEligible(event) { super.mouseDown(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? { makeContextMenu?(nil) }
    func applyVisualTheme() {
        needsDisplay = true
        addButton.needsDisplay = true
        all.needsDisplay = true
        buttons.forEach { $0.needsDisplay = true }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyVisualTheme()
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.height > 4 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let theme = WorkspaceVisualThemePreferences.current
        if let surface = theme.linkBarSurface(dark: dark) {
            surface.setFill()
            bounds.fill()
        }
        if theme != .classic, theme.linkBarStyle != .unifiedBand {
            theme.dividerColor(dark: dark).setFill()
            NSRect(x: 0, y: bounds.maxY - 0.5, width: bounds.width, height: 0.5).fill()
        }
        NSColor.separatorColor.withAlphaComponent(dark ? 0.55 : 0.48).setFill()
        NSRect(x: 36.5, y: floor((bounds.height - 14) / 2), width: 1, height: 14).fill()
    }
    func cancelActiveMenus() {
        Self.activeFolderPopup?.menu?.cancelTrackingWithoutAnimation()
        all.menu?.cancelTrackingWithoutAnimation()
    }
    func invalidateDragSources() { generation = UUID(); clearDropIndicator() }
    /// Native menu rows keep keyboard selection, while this view supplies mouse dragging.
    func makeMenuLinkButton(_ target: Target, title: String, detail: String, icon: SessionListIcon, open: @escaping () -> Void) -> LinkButton {
        let button = LinkButton(frame: NSRect(x: 0, y: 0, width: min(420, max(180, (title as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width + 58)), height: 28))
        button.bar = self; button.generation = generation; button.destination = target
        button.title = title; button.font = .menuFont(ofSize: 0); button.isBordered = false
        button.image = icon.menuImage(); button.imagePosition = .imageLeading; button.imageScaling = .scaleNone
        button.autoresizingMask = [.width]; button.toolTip = detail + "\n按住拖动到链接栏可移动此项目"
        button.setAccessibilityLabel(title); button.target = button; button.action = #selector(LinkButton.activate)
        button.clicked = { [weak button] in
            button?.closeMenu(); open()
        }
        button.makeMenu = { [weak self] in self?.makeContextMenu?(target) }
        return button
    }
    private func beginLinkDrag(_ source: LinkButton, event: NSEvent) {
        guard source.generation == generation, let window, let sourceWindow = source.window, let target = source.destination else { return }
        let item = NSPasteboardItem(); item.setString(target.key, forType: Self.pasteboardType)
        let drag = NSDraggingItem(pasteboardWriter: item)
        let fromMenu = source.enclosingMenuItem != nil
        let image = !fromMenu ? source.renderDragPreview() : {
            let font = NSFont.systemFont(ofSize: 12)
            let textSize = (source.title as NSString).size(withAttributes: [.font: font])
            let size = NSSize(width: min(220, max(80, ceil(textSize.width) + 36)), height: 26)
            return NSImage(size: size, flipped: true) { rect in
                let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 1.5), xRadius: 6, yRadius: 6)
                NSColor.windowBackgroundColor.withAlphaComponent(0.95).setFill(); pill.fill()
                NSColor.separatorColor.setStroke(); pill.lineWidth = 1; pill.stroke()
                let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
                let textRect = NSRect(x: 10, y: (rect.height - ceil(textSize.height)) / 2, width: max(0, rect.width - 20), height: ceil(textSize.height))
                (source.title as NSString).draw(in: textRect, withAttributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
                return true
            }
        }()
        let localPointer = source.convert(event.locationInWindow, from: nil)
        let origin = Self.dragPreviewOrigin(in: source.bounds, previewSize: image.size, pointer: localPointer, fromMenu: fromMenu)
        let screenRect = sourceWindow.convertToScreen(source.convert(NSRect(origin: origin, size: image.size), to: nil))
        drag.setDraggingFrame(convert(window.convertFromScreen(screenRect), from: nil), contents: image)
        let location = window.convertPoint(fromScreen: sourceWindow.convertPoint(toScreen: event.locationInWindow))
        guard let translated = NSEvent.mouseEvent(with: .leftMouseDragged, location: location, modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) else { return }
        // Anchor the drag to the permanent toolbar, not the temporary menu window.
        // Retain its row until completion even after the menu has closed.
        activeDragSource = source
        source.closeMenu()
        let begin = { [weak self] in
            guard let self, self.activeDragSource === source, source.generation == self.generation else { self?.endLinkDrag(); return }
            self.beginDraggingSession(with: [drag], event: translated, source: source)
        }
        if fromMenu { DispatchQueue.main.async(execute: begin) } else { begin() }
    }
    private func endLinkDrag() { clearDropIndicator(); activeDragSource = nil }
    @objc private func addCurrentSession() { guard addButton.isEnabled else { return }; onAdd?() }
    func updateAddButton(sessionName: String?) {
        addButton.isEnabled = sessionName != nil
        addButton.toolTip = sessionName.map { "添加到链接栏：" + $0 } ?? "添加到链接栏（请先选择会话标签）"
    }
    private static func addLinkImage() -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        let image = (NSImage(systemSymbolName: "link.badge.plus", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "plus", accessibilityDescription: nil))!
            .withSymbolConfiguration(config)!
        image.isTemplate = true
        return image
    }
    func update(_ entries: [Entry], menu: NSMenu) {
        buttons.forEach { $0.removeFromSuperview() }; buttons = []
        for entry in entries {
            let button = LinkButton()
            button.bar = self; button.generation = generation
            button.destination = entry.target; button.profileID = entry.profileID; button.title = entry.title
            button.isBordered = false; button.font = .systemFont(ofSize: 12); button.lineBreakMode = .byTruncatingTail
            switch entry.target {
            case .folder: button.applyIconStyle(.folder)
            case .session: button.applyIconStyle(.session(entry.kind ?? .ssh, shortcut: false))
            case .link: button.applyIconStyle(.session(entry.kind ?? .ssh, shortcut: true))
            }
            button.toolTip = entry.detail; button.setAccessibilityLabel(entry.title)
            button.target = button; button.action = #selector(LinkButton.activate)
            button.clicked = { [weak self, weak button] in guard let button else { return }; self?.onOpen?(entry.target, button) }
            button.makeMenu = { [weak self] in self?.makeContextMenu?(entry.target) }
            canvas.addSubview(button); buttons.append(button)
        }
        hint.isHidden = !entries.isEmpty
        let heading = NSMenuItem(title: "", action: nil, keyEquivalent: ""); menu.insertItem(heading, at: 0)
        all.menu = menu; needsLayout = true
    }
    private func resolvedDrop(_ info: NSDraggingInfo) -> (Target, DropPosition, NSRect)? {
        guard info.draggingSourceOperationMask.contains(.move),
              let source = info.draggingSource as? LinkButton, source.bar === self,
              source.generation == generation, let target = source.destination,
              info.draggingPasteboard.string(forType: Self.pasteboardType) == target.key else { return nil }
        let point = canvas.convert(info.draggingLocation, from: nil)
        guard canvas.visibleRect.contains(point) else { return nil }
        let maxMarkerX = max(0, canvas.bounds.width - 2)
        if let index = buttons.firstIndex(where: { $0.frame.contains(point) }) {
            let button = buttons[index], fraction = (point.x - button.frame.minX) / button.frame.width
            let leaf: Bool; if case .folder = target { leaf = false } else { leaf = true }
            if leaf, case .folder(let path) = button.destination!, fraction > 0.2 && fraction < 0.8 {
                return (target, .folder(path), button.frame.insetBy(dx: 0.5, dy: 1.5))
            }
            let before = fraction < 0.5 ? index : index + 1
            let next = buttons.indices.contains(before) ? buttons[before].destination : nil
            let rawX = buttons.indices.contains(before) ? buttons[before].frame.minX - 2.5 : button.frame.maxX + 0.5
            return (target, .before(next), NSRect(x: max(0, min(maxMarkerX, rawX)), y: 4, width: 2, height: 22))
        }
        let next = buttons.first { $0.frame.minX > point.x }
        let rawX = next.map { $0.frame.minX - 2.5 } ?? ((buttons.last?.frame.maxX ?? 0) + 1.5)
        return (target, .before(next?.destination), NSRect(x: max(0, min(maxMarkerX, rawX)), y: 4, width: 2, height: 22))
    }
    func updateDrop(_ info: NSDraggingInfo) -> NSDragOperation {
        let point = convert(info.draggingLocation, from: nil)
        // Continue scrolling when the pointer is held near either edge.
        if scroll.frame.contains(point) {
            let dx: CGFloat = point.x < scroll.frame.minX + 18 ? -16 : (point.x > scroll.frame.maxX - 18 ? 16 : 0)
            if dx != 0 { setScrollOffset(scroll.contentView.bounds.minX + dx) }
        }
        guard let (source, position, rect) = resolvedDrop(info), canDrop?(source, position) == true else { clearDropIndicator(); return [] }
        indicator.folder = { if case .folder = position { return true }; return false }()
        indicator.frame = rect; canvas.addSubview(indicator, positioned: .above, relativeTo: nil); indicator.needsDisplay = true
        return .move
    }
    func performDrop(_ info: NSDraggingInfo) -> Bool {
        defer { clearDropIndicator() }
        guard let (source, position, _) = resolvedDrop(info), canDrop?(source, position) == true else { return false }
        return onDrop?(source, position) ?? false
    }
    func clearDropIndicator() { indicator.removeFromSuperview() }
    override func layout() {
        super.layout()
        let controlH = min(26, max(22, bounds.height - 2))
        let controlY = floor((bounds.height - controlH) / 2)
        addButton.frame = NSRect(x: 6, y: controlY, width: 26, height: controlH)
        scroll.frame = NSRect(x: 42, y: 0, width: max(0, bounds.width - 74), height: bounds.height)
        all.frame = NSRect(x: max(0, bounds.width - 30), y: controlY, width: 24, height: controlH)
        var x: CGFloat = 0
        let leading = LinkButton.leadingPadding + LinkButton.iconSlotWidth + LinkButton.iconTextGap
        for button in buttons {
            let isFolder: Bool
            if let d = button.destination, case .folder = d { isFolder = true } else { isFolder = false }
            let liveReserve: CGFloat = (!isFolder && button.hasLiveTab) ? 10 : 0
            let extra = leading + (isFolder ? LinkButton.folderTrailingReserved : LinkButton.linkTrailingPadding) + liveReserve
            let minWidth: CGFloat = isFolder ? 56 : 44
            let textWidth = ceil((button.title as NSString).size(withAttributes: [.font: button.font!]).width)
            let width = min(220, max(minWidth, textWidth + extra))
            button.frame = NSRect(x: x, y: controlY, width: width, height: controlH)
            x += width + 3
        }
        contentWidth = buttons.last?.frame.maxX ?? 0
        canvas.setFrameSize(NSSize(width: max(scroll.contentSize.width, contentWidth), height: max(0, bounds.height)))
        setScrollOffset(scroll.contentView.bounds.minX)
        all.hasOverflow = maxScrollOffset > 0.5
        hint.frame = NSRect(x: 6, y: floor((bounds.height - 17) / 2), width: max(0, scroll.contentSize.width - 12), height: 17)
    }
}
