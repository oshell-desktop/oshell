// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

/// Tactile minimalist toolbar button supporting solid primary accent, elevated surface,
/// capsule-group segment, active push-toggle highlight, status dot, and 1-click popup menu.
final class ModernToolbarButton: NSControl {
    enum Style {
        case ghost
        case surface
        case primaryAccent
        case capsuleSegment
        case alertPill(NSColor)
    }

    var style: Style = .ghost { didSet { needsDisplay = true } }
    var titleText: String = "" { didSet { if oldValue != titleText { needsDisplay = true } } }
    var compactTitleText: String?
    var showsLabel: Bool = true { didSet { if oldValue != showsLabel { needsDisplay = true } } }
    var iconImage: NSImage? { didSet { needsDisplay = true } }
    var iconTintOverride: NSColor? { didSet { needsDisplay = true } }
    var badgeMonospaceText: String? { didSet { needsDisplay = true } }
    var isActiveToggle: Bool = false { didSet { if oldValue != isActiveToggle { needsDisplay = true } } }
    var showsDropdownChevron: Bool = false { didSet { if oldValue != showsDropdownChevron { needsDisplay = true } } }
    var statusDotColor: NSColor? { didSet { needsDisplay = true } }

    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var contextMenuProvider: (() -> NSMenu?)?

    private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
    private var isPressed = false { didSet { if oldValue != isPressed { needsDisplay = true } } }
    private var isMenuOpen = false { didSet { if oldValue != isMenuOpen { needsDisplay = true } } }
    private var isTrackingClick = false
    private var tracking: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    init(
        identifier: String,
        title: String = "",
        icon: NSImage? = nil,
        style: Style = .ghost,
        showsChevron: Bool = false,
        tooltip: String
    ) {
        self.titleText = title
        self.iconImage = icon
        self.style = style
        self.showsDropdownChevron = showsChevron
        super.init(frame: .zero)
        self.identifier = .init(identifier)
        self.toolTip = tooltip
        setAccessibilityElement(true)
        setAccessibilityRole(menuProvider != nil || showsChevron ? .popUpButton : .button)
        setAccessibilityLabel(title.isEmpty ? tooltip : title)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var visibleLabel: String {
        if showsLabel { return titleText }
        return compactTitleText ?? ""
    }

    func preferredWidth() -> CGFloat {
        let label = visibleLabel
        let font = NSFont.systemFont(ofSize: 12, weight: labelFontWeight)
        var width: CGFloat = 0
        let hasVisualIcon = iconImage != nil || badgeMonospaceText != nil
        if hasVisualIcon { width += 15 }
        if statusDotColor != nil, !hasVisualIcon { width += 7 }
        if !label.isEmpty {
            if width > 0 { width += 5 }
            width += ceil((label as NSString).size(withAttributes: [.font: font]).width)
        }
        if statusDotColor != nil, hasVisualIcon { width += 8 }
        if showsDropdownChevron {
            width += (width > 0 ? 5 : 0) + 8
        }
        let horizontalPad: CGFloat
        switch style {
        case .primaryAccent: horizontalPad = 20
        case .surface, .alertPill: horizontalPad = label.isEmpty ? 14 : 18
        case .ghost: horizontalPad = label.isEmpty ? 13 : 16
        case .capsuleSegment: horizontalPad = label.isEmpty ? 13 : 16
        }
        return max(26, width + horizontalPad)
    }

    private var labelFontWeight: NSFont.Weight {
        switch style {
        case .primaryAccent, .alertPill: return .semibold
        default: return isActiveToggle ? .semibold : .medium
        }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(next)
        tracking = next
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { isHovered = isEnabled }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, !isTrackingClick else { return }
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else {
            PopupPresentation.focusActiveModal()
            return
        }
        isTrackingClick = true
        defer { isTrackingClick = false }
        if let menu = menuProvider?() {
            isMenuOpen = true
            let origin = NSPoint(x: 0, y: isFlipped ? bounds.maxY + 3 : -3)
            menu.popUp(positioning: nil, at: origin, in: self)
            isMenuOpen = false
            isHovered = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
            return
        }
        isPressed = true
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            inside = bounds.insetBy(dx: -4, dy: -4).contains(point)
            isPressed = inside && next.type != .leftMouseUp
            if next.type == .leftMouseUp { break }
        }
        isPressed = false
        guard inside else { return }
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else {
            PopupPresentation.focusActiveModal()
            return
        }
        onClick?()
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let activeHover = isEnabled && (isHovered || isMenuOpen)
        let activePress = isEnabled && isPressed

        let radius: CGFloat
        let rect: NSRect
        switch style {
        case .capsuleSegment:
            radius = theme.toolbarStyle == .segmentedPills ? 6.5 : (theme.toolbarStyle == .compactOps ? 4.5 : 5)
            rect = bounds.insetBy(dx: 1, dy: 1)
        default:
            radius = theme.toolbarStyle == .segmentedPills ? 7.5 : (theme.toolbarStyle == .compactOps ? 5 : 6)
            rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        }
        guard rect.width > 4, rect.height > 4 else { return }
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        let fg: NSColor
        switch style {
        case .primaryAccent:
            let base = theme.primaryActionFill(dark: dark)
            let fill: NSColor
            if !isEnabled {
                fill = (theme.elevatedControlSurface(dark: dark) ?? .quaternaryLabelColor).withAlphaComponent(0.55)
                fg = theme.secondaryTextColor(dark: dark).withAlphaComponent(0.5)
            } else if activePress {
                fill = base.blended(withFraction: 0.16, of: .black) ?? base
                fg = theme.accentForegroundColor(dark: dark)
            } else if activeHover {
                fill = base.blended(withFraction: 0.12, of: .white) ?? base
                fg = theme.accentForegroundColor(dark: dark)
            } else {
                fill = base
                fg = theme.accentForegroundColor(dark: dark)
            }
            fill.setFill(); path.fill()
            if isEnabled {
                NSColor.white.withAlphaComponent(dark ? 0.20 : 0.24).setStroke()
                path.lineWidth = 0.8; path.stroke()
            }

        case .alertPill(let pillColor):
            let fillAlpha: CGFloat = activePress ? 0.26 : (activeHover ? 0.20 : 0.14)
            pillColor.withAlphaComponent(fillAlpha).setFill(); path.fill()
            pillColor.withAlphaComponent(activeHover ? 0.52 : 0.36).setStroke()
            path.lineWidth = 1; path.stroke()
            fg = pillColor

        case .surface:
            if isActiveToggle {
                theme.accentColor.withAlphaComponent(dark ? 0.15 : 0.11).setFill(); path.fill()
                theme.accentColor.withAlphaComponent(dark ? 0.38 : 0.30).setStroke()
                path.lineWidth = 1; path.stroke()
                fg = theme.readableAccentColor(dark: dark)
            } else {
                let base = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
                let fill: NSColor
                if !isEnabled {
                    fill = base.withAlphaComponent(0.45)
                } else if activePress {
                    fill = base.blended(withFraction: 0.16, of: theme.accentColor) ?? base
                } else if activeHover {
                    fill = base.blended(withFraction: 0.08, of: dark ? .white : .black) ?? base
                } else {
                    fill = base
                }
                fill.setFill(); path.fill()
                let restBorder: NSColor
                if !dark && theme == .alabasterInk {
                    restBorder = WorkspaceVisualTheme.hex(0x1B1E23).withAlphaComponent(0.13)
                } else {
                    restBorder = theme.dividerColor(dark: dark)
                }
                let border = activeHover
                    ? theme.accentColor.withAlphaComponent(0.36)
                    : restBorder
                border.setStroke(); path.lineWidth = 1; path.stroke()
                fg = isEnabled ? theme.primaryTextColor(dark: dark) : theme.secondaryTextColor(dark: dark).withAlphaComponent(0.45)
            }

        case .ghost:
            if isActiveToggle {
                theme.accentColor.withAlphaComponent(dark ? 0.15 : 0.11).setFill(); path.fill()
                theme.accentColor.withAlphaComponent(dark ? 0.36 : 0.28).setStroke()
                path.lineWidth = 1; path.stroke()
                fg = theme.readableAccentColor(dark: dark)
            } else {
                if activePress || activeHover {
                    let base = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
                    base.withAlphaComponent(activePress ? 0.95 : 0.85).setFill(); path.fill()
                    (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.10).setStroke()
                    path.lineWidth = 1; path.stroke()
                }
                fg = isEnabled
                    ? (activeHover ? theme.primaryTextColor(dark: dark) : theme.primaryTextColor(dark: dark).withAlphaComponent(0.86))
                    : theme.secondaryTextColor(dark: dark).withAlphaComponent(0.42)
            }

        case .capsuleSegment:
            if isActiveToggle {
                theme.accentColor.withAlphaComponent(dark ? 0.16 : 0.12).setFill(); path.fill()
                fg = theme.readableAccentColor(dark: dark)
            } else {
                if activePress || activeHover {
                    (dark ? NSColor.white : NSColor.black).withAlphaComponent(activePress ? 0.11 : 0.07).setFill()
                    path.fill()
                }
                fg = isEnabled
                    ? (activeHover ? theme.primaryTextColor(dark: dark) : theme.primaryTextColor(dark: dark).withAlphaComponent(0.88))
                    : theme.secondaryTextColor(dark: dark).withAlphaComponent(0.38)
            }
        }

        let label = visibleLabel
        let font = NSFont.systemFont(ofSize: 12, weight: labelFontWeight)
        let labelSize = label.isEmpty ? .zero : (label as NSString).size(withAttributes: [.font: font])

        let monoFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        let monoSize = badgeMonospaceText.map { ($0 as NSString).size(withAttributes: [.font: monoFont]) } ?? .zero

        let hasIcon = iconImage != nil || badgeMonospaceText != nil
        var totalWidth: CGFloat = 0
        if badgeMonospaceText != nil {
            totalWidth += ceil(monoSize.width)
        } else if iconImage != nil {
            totalWidth += 14
        }
        if statusDotColor != nil, !hasIcon {
            totalWidth += 6
        }
        if !label.isEmpty {
            if totalWidth > 0 { totalWidth += 5 }
            totalWidth += ceil(labelSize.width)
        }
        if statusDotColor != nil, hasIcon {
            totalWidth += 8
        }
        if showsDropdownChevron {
            totalWidth += (totalWidth > 0 ? 5 : 0) + 7
        }

        var x = round(bounds.midX - totalWidth / 2)
        let midY = bounds.midY

        if let dot = statusDotColor, !hasIcon {
            dot.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: midY - 3, width: 6, height: 6)).fill()
            x += 6 + (label.isEmpty ? 0 : 5)
        }

        if let mono = badgeMonospaceText {
            let tint = isEnabled ? (iconTintOverride ?? theme.readableAccentColor(dark: dark)) : fg
            let r = NSRect(x: x, y: midY - monoSize.height / 2, width: ceil(monoSize.width) + 2, height: ceil(monoSize.height))
            (mono as NSString).draw(in: r, withAttributes: [.font: monoFont, .foregroundColor: tint])
            x += ceil(monoSize.width) + (label.isEmpty ? 0 : 5)
        } else if let rawIcon = iconImage {
            let iconColor = isEnabled ? (iconTintOverride ?? fg) : fg
            if rawIcon.isTemplate {
                let tinted = (rawIcon.copy() as? NSImage) ?? rawIcon
                tinted.lockFocus()
                iconColor.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                tinted.isTemplate = false
                let targetSize = NSSize(width: min(14, max(12, rawIcon.size.width * 0.88)), height: min(14, max(12, rawIcon.size.height * 0.88)))
                let imgRect = NSRect(x: x + (14 - targetSize.width) / 2, y: midY - targetSize.height / 2, width: targetSize.width, height: targetSize.height)
                tinted.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                let imgRect = NSRect(x: x, y: midY - 7, width: 14, height: 14)
                rawIcon.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.45, respectFlipped: true, hints: nil)
            }
            x += 14 + (label.isEmpty ? 0 : 5)
        }

        if !label.isEmpty {
            let textRect = NSRect(x: x, y: midY - labelSize.height / 2, width: ceil(labelSize.width) + 2, height: ceil(labelSize.height))
            (label as NSString).draw(in: textRect, withAttributes: [.font: font, .foregroundColor: fg])
            x += ceil(labelSize.width)
        }

        if let dot = statusDotColor, hasIcon {
            x += 3
            dot.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: midY - 2.75, width: 5.5, height: 5.5)).fill()
            x += 5.5
        }

        if showsDropdownChevron {
            if x > round(bounds.midX - totalWidth / 2) { x += 5 }
            let chevron = NSBezierPath()
            chevron.move(to: NSPoint(x: x, y: midY + 1.6))
            chevron.line(to: NSPoint(x: x + 3.3, y: midY - 1.9))
            chevron.line(to: NSPoint(x: x + 6.6, y: midY + 1.6))
            chevron.lineWidth = 1.25
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            fg.withAlphaComponent(isEnabled ? 0.72 : 0.40).setStroke()
            chevron.stroke()
        }
    }
}

/// Split properties capsule segment: left icon edits current SSH session (or falls back to menu when blank/local),
/// right chevron always opens the full session/defaults properties menu.
final class ModernPropertiesSplitControl: NSControl {
    var canEditCurrent = false { didSet { needsDisplay = true } }
    var onEditCurrent: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    private enum Zone { case none, main, arrow }
    private var hoveredZone: Zone = .none { didSet { if oldValue != hoveredZone { needsDisplay = true } } }
    private var menuOpen = false { didSet { if oldValue != menuOpen { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("modernToolbar.sessionProperties")
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("会话属性")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var arrowDividerX: CGFloat { max(22, bounds.width - 16) }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(next)
        tracking = next
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        guard isEnabled else { hoveredZone = .none; return }
        let p = convert(event.locationInWindow, from: nil)
        hoveredZone = p.x >= arrowDividerX ? .arrow : .main
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hoveredZone = .none }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else {
            PopupPresentation.focusActiveModal()
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        if p.x < arrowDividerX, canEditCurrent {
            onEditCurrent?()
        } else if let menu = menuProvider?() {
            menuOpen = true
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY + 3 : -3), in: self)
            menuOpen = false
            hoveredZone = .none
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let splitX = arrowDividerX

        if isEnabled && (hoveredZone == .main && !menuOpen) {
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.07).setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: splitX - 1, height: bounds.height - 2), xRadius: 5, yRadius: 5).fill()
        }
        if isEnabled && (hoveredZone == .arrow || menuOpen) {
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(menuOpen ? 0.11 : 0.07).setFill()
            NSBezierPath(roundedRect: NSRect(x: splitX, y: 1, width: bounds.width - splitX - 1, height: bounds.height - 2), xRadius: 5, yRadius: 5).fill()
        }
        if hoveredZone != .none || menuOpen {
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.10).setFill()
            NSRect(x: splitX, y: 5, width: 1, height: max(8, bounds.height - 10)).fill()
        }

        let fg = isEnabled
            ? theme.primaryTextColor(dark: dark).withAlphaComponent(canEditCurrent || hoveredZone != .none ? 0.90 : 0.72)
            : theme.secondaryTextColor(dark: dark).withAlphaComponent(0.38)

        let rawIcon = WorkspaceToolbarIcon.session.image
        if let tinted = rawIcon.copy() as? NSImage {
            tinted.lockFocus()
            fg.set()
            NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
            tinted.unlockFocus()
            tinted.isTemplate = false
            let imgRect = NSRect(x: round((splitX - 15) / 2), y: bounds.midY - 6.5, width: 15, height: 13)
            tinted.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        let cx = splitX + (bounds.width - splitX - 6.4) / 2
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: cx, y: bounds.midY + 1.5))
        chevron.line(to: NSPoint(x: cx + 3.2, y: bounds.midY - 1.8))
        chevron.line(to: NSPoint(x: cx + 6.4, y: bounds.midY + 1.5))
        chevron.lineWidth = 1.25
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        fg.withAlphaComponent(0.74).setStroke()
        chevron.stroke()
    }
}

/// Central Quick Connect & Session Search Omnibar:
/// Main body triggers QuickSessionPicker (⌘K / ⌥⌘O); right bolt segment pops up favorite quick-connect servers.
final class ToolbarQuickOmnibar: NSControl {
    var shortcutBadge: String = "⌥⌘O" { didSet { if oldValue != shortcutBadge { needsDisplay = true } } }
    var placeholderText: String = "快速连接 / 搜索主机…" { didSet { if oldValue != placeholderText { needsDisplay = true } } }
    var onOpenSwitcher: (() -> Void)?
    var quickMenuProvider: (() -> NSMenu?)?

    private enum Zone { case none, search, favorites }
    private var hoveredZone: Zone = .none { didSet { if oldValue != hoveredZone { needsDisplay = true } } }
    private var menuOpen = false { didSet { if oldValue != menuOpen { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("modernToolbar.quickOmnibar")
        toolTip = "点击搜索并快速切换 / 连接会话；右侧闪电展开收藏快捷连接菜单"
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("快速连接与搜索会话")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var favoritesDividerX: CGFloat { max(32, bounds.width - 34) }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(next)
        tracking = next
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        guard isEnabled else { hoveredZone = .none; return }
        let p = convert(event.locationInWindow, from: nil)
        hoveredZone = p.x >= favoritesDividerX ? .favorites : .search
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hoveredZone = .none }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else {
            if event.clickCount == 1, !event.modifierFlags.contains(.control),
               let window, !window.styleMask.contains(.fullScreen) {
                window.performDrag(with: event)
            }
            return
        }
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else {
            PopupPresentation.focusActiveModal()
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        if p.x >= favoritesDividerX, let menu = quickMenuProvider?() {
            menuOpen = true
            menu.popUp(positioning: nil, at: NSPoint(x: max(0, bounds.width - 200), y: isFlipped ? bounds.maxY + 3 : -3), in: self)
            menuOpen = false
            hoveredZone = .none
            return
        }
        guard let window else { onOpenSwitcher?(); return }
        let start = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                let end = convert(next.locationInWindow, from: nil)
                if bounds.insetBy(dx: -4, dy: -4).contains(end) {
                    guard !PopupPresentation.blocksTopLevelPresentation(over: window) else {
                        PopupPresentation.focusActiveModal()
                        return
                    }
                    onOpenSwitcher?()
                }
                return
            }
            let cur = next.locationInWindow
            if hypot(cur.x - start.x, cur.y - start.y) >= 4 {
                if !window.styleMask.contains(.fullScreen) {
                    window.performDrag(with: event)
                }
                return
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let isHot = isEnabled && (hoveredZone != .none || menuOpen)

        if isHot {
            let glow = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
            theme.accentColor.withAlphaComponent(dark ? 0.11 : 0.09).setFill()
            glow.fill()
        }

        let rect = bounds.insetBy(dx: 1, dy: 1)
        let wellRadius: CGFloat = theme.toolbarStyle == .segmentedPills ? 8.5 : (theme.toolbarStyle == .compactOps ? 5.5 : 7)
        let wellPath = NSBezierPath(roundedRect: rect, xRadius: wellRadius, yRadius: wellRadius)
        let wellFill = theme.insetWellSurface(dark: dark) ?? .textBackgroundColor
        wellFill.setFill(); wellPath.fill()

        let splitX = favoritesDividerX
        if isEnabled && (hoveredZone == .favorites || menuOpen) {
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: NSRect(x: splitX + 1, y: 2, width: rect.maxX - splitX - 2, height: rect.height - 2), xRadius: max(4, wellRadius - 2), yRadius: max(4, wellRadius - 2)).fill()
        }

        let restStroke: NSColor
        if !dark && theme == .alabasterInk {
            restStroke = WorkspaceVisualTheme.hex(0x1B1E23).withAlphaComponent(0.145)
        } else if theme.toolbarStyle == .segmentedPills {
            restStroke = theme.dividerColor(dark: dark)
        } else {
            restStroke = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.10 : 0.12)
        }
        let stroke = isHot
            ? theme.accentColor.withAlphaComponent(dark ? 0.48 : 0.42)
            : restStroke
        stroke.setStroke(); wellPath.lineWidth = 1; wellPath.stroke()

        let midY = bounds.midY
        // Magnifying glass icon in readable accent
        if let glass = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
                .applying(.init(paletteColors: [theme.readableAccentColor(dark: dark)]))
            let img = glass.withSymbolConfiguration(cfg) ?? glass
            img.draw(in: NSRect(x: 9, y: midY - 6, width: 12, height: 12), from: .zero, operation: .sourceOver, fraction: isEnabled ? 0.95 : 0.4, respectFlipped: true, hints: nil)
        }

        // Shortcut keycap badge (when wide enough)
        var textMaxX = splitX - 6
        if !shortcutBadge.isEmpty, bounds.width >= 204 {
            let badgeFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
            let bSize = (shortcutBadge as NSString).size(withAttributes: [.font: badgeFont])
            let bWidth = ceil(bSize.width) + 10
            let bRect = NSRect(x: splitX - bWidth - 6, y: midY - 8.5, width: bWidth, height: 17)
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.06 : 0.05).setFill()
            NSBezierPath(roundedRect: bRect, xRadius: 4, yRadius: 4).fill()
            (shortcutBadge as NSString).draw(
                in: NSRect(x: bRect.minX + 5, y: midY - bSize.height / 2, width: ceil(bSize.width) + 2, height: ceil(bSize.height)),
                withAttributes: [.font: badgeFont, .foregroundColor: theme.secondaryTextColor(dark: dark)]
            )
            textMaxX = bRect.minX - 6
        }

        // Search placeholder text (gracefully hides if ultra-compact < 104pt so glass + bolt pill still works cleanly)
        if bounds.width >= 104 {
            let displayPrompt = bounds.width < 190 ? (bounds.width < 145 ? "搜索…" : "搜索主机…") : placeholderText
            let textFont = NSFont.systemFont(ofSize: 12, weight: .regular)
            let textColor = hoveredZone == .search ? theme.primaryTextColor(dark: dark) : theme.secondaryTextColor(dark: dark)
            let pStyle = NSMutableParagraphStyle(); pStyle.lineBreakMode = .byTruncatingTail
            let tHeight = ceil((displayPrompt as NSString).size(withAttributes: [.font: textFont]).height)
            let tWidth = max(18, textMaxX - 25)
            (displayPrompt as NSString).draw(
                in: NSRect(x: 25, y: midY - tHeight / 2, width: tWidth, height: tHeight),
                withAttributes: [.font: textFont, .foregroundColor: textColor, .paragraphStyle: pStyle]
            )
        }

        // Internal hairline before favorites bolt
        theme.dividerColor(dark: dark).setFill()
        NSRect(x: splitX, y: 6, width: 1, height: max(10, bounds.height - 12)).fill()

        // Bolt + tiny chevron on right segment
        let boltColor = theme.directoryFolderColor(dark: dark)
        if let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                .applying(.init(paletteColors: [boltColor]))
            let img = bolt.withSymbolConfiguration(cfg) ?? bolt
            img.draw(in: NSRect(x: splitX + 6, y: midY - 5.5, width: 11, height: 11), from: .zero, operation: .sourceOver, fraction: isEnabled ? 0.95 : 0.4, respectFlipped: true, hints: nil)
        }
        let cx = splitX + 20
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: cx, y: midY + 1.4))
        chevron.line(to: NSPoint(x: cx + 2.8, y: midY - 1.6))
        chevron.line(to: NSPoint(x: cx + 5.6, y: midY + 1.4))
        chevron.lineWidth = 1.2
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        theme.secondaryTextColor(dark: dark).withAlphaComponent(0.8).setStroke()
        chevron.stroke()
    }
}

/// Bordered capsule container grouping related toolbar segment controls cleanly with 1px internal dividers.
extension NSView {
    @discardableResult func performWindowDragIfEligible(_ event: NSEvent) -> Bool {
        guard event.clickCount == 1, !event.modifierFlags.contains(.control),
              let window, !window.styleMask.contains(.fullScreen) else { return false }
        window.performDrag(with: event)
        return true
    }
}

final class ModernCapsuleGroupView: NSView {
    private(set) var items: [NSView]
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if !performWindowDragIfEligible(event) { super.mouseDown(with: event) }
    }

    init(items: [NSView]) {
        self.items = items
        super.init(frame: .zero)
        wantsLayer = true
        items.forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func sizeAndLayout(itemWidths: [CGFloat], height: CGFloat = 26) -> CGFloat {
        var x: CGFloat = 2
        var visibleIndex = 0
        for (idx, item) in items.enumerated() {
            let w = itemWidths[idx]
            if item.isHidden || w <= 0 {
                item.frame = .zero
                continue
            }
            if visibleIndex > 0 { x += 1 } // 1pt divider slot
            item.frame = NSRect(x: x, y: 1, width: w, height: height - 2)
            x += w
            visibleIndex += 1
        }
        let total = visibleIndex > 0 ? (x + 2) : 0
        needsDisplay = true
        return total
    }

    override func draw(_ dirtyRect: NSRect) {
        let visible = items.filter { !$0.isHidden && $0.frame.width > 0 }
        guard !visible.isEmpty else { return }
        let theme = WorkspaceVisualThemePreferences.current
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let base = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
        let podFill: NSColor
        if !dark {
            podFill = base
        } else if theme.toolbarStyle == .segmentedPills {
            podFill = base.blended(withFraction: 0.14, of: theme.insetWellSurface(dark: dark) ?? .black) ?? base
        } else {
            podFill = base.blended(withFraction: 0.22, of: theme.insetWellSurface(dark: dark) ?? .black) ?? base
        }
        let radius: CGFloat = theme.toolbarStyle == .segmentedPills ? 8.5 : (theme.toolbarStyle == .compactOps ? 5.5 : 7)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        podFill.setFill(); path.fill()
        let border: NSColor
        if !dark && theme == .alabasterInk {
            border = WorkspaceVisualTheme.hex(0x1B1E23).withAlphaComponent(0.125)
        } else if theme.toolbarStyle == .segmentedPills || theme.toolbarStyle == .compactOps {
            border = theme.dividerColor(dark: dark)
        } else {
            border = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.085 : 0.10)
        }
        border.setStroke()
        path.lineWidth = 1; path.stroke()

        if visible.count > 1 {
            let internalSep = (!dark && theme == .alabasterInk)
                ? WorkspaceVisualTheme.hex(0x1B1E23).withAlphaComponent(0.09)
                : (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.075 : 0.08)
            internalSep.setFill()
            for item in visible.dropFirst() {
                NSRect(x: item.frame.minX - 1, y: 5, width: 1, height: max(8, bounds.height - 10)).fill()
            }
        }
    }
}

/// Fused 40pt single-row workspace header toolbar (Scheme A):
/// Left: [Traffic Lights] [Sidebar] [Catalog] | [+ New Session] [>_ Local] [SFTP]
/// Center: [Quick Connect / Search Host Omnibar + Bolt Menu]
/// Right: [Split ▾ | View ▾]  [Search | Properties ▾ | Tools ▾]  (Active Recording / Sync Input Pills)  [• MCP]  [Proxy | Sync | (Update) | Settings]
final class ModernHeaderToolbarView: NSView {
    static let barHeight: CGFloat = 40

    private weak var workspace: WorkspaceController?

    let sidebarButton: ModernToolbarButton
    let catalogButton: ModernToolbarButton
    private let leftDivider = ThemedDividerView()
    let newSessionButton: ModernToolbarButton
    let localTerminalButton: ModernToolbarButton
    let filesButton: ModernToolbarButton

    let quickOmnibar = ToolbarQuickOmnibar(frame: .zero)

    let splitMenuButton: ModernToolbarButton
    let viewLayoutButton: ModernToolbarButton
    let layoutCapsule: ModernCapsuleGroupView

    let findButton: ModernToolbarButton
    let propertiesControl = ModernPropertiesSplitControl(frame: .zero)
    let toolsButton: ModernToolbarButton
    let sessionToolsCapsule: ModernCapsuleGroupView

    let activeRecordPill: ModernToolbarButton
    let activeSyncInputPill: ModernToolbarButton

    let mcpButton: ModernToolbarButton

    let proxyButton: ModernToolbarButton
    let syncButton: ModernToolbarButton
    let updatePill: ModernToolbarButton
    let settingsButton: ModernToolbarButton
    let systemCapsule: ModernCapsuleGroupView

    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if !performWindowDragIfEligible(event) { super.mouseDown(with: event) }
    }

    init(workspace: WorkspaceController) {
        self.workspace = workspace

        sidebarButton = ModernToolbarButton(
            identifier: "modernToolbar.sidebar",
            icon: WorkspaceToolbarIcon.sidebar.image,
            style: .ghost,
            tooltip: "显示 / 隐藏左侧会话目录树"
        )
        catalogButton = ModernToolbarButton(
            identifier: "modernToolbar.catalog",
            title: "会话库",
            icon: WorkspaceToolbarIcon.catalog.image,
            style: .surface,
            tooltip: "打开会话管理窗口（Esc 关闭）"
        )
        newSessionButton = ModernToolbarButton(
            identifier: "modernToolbar.newSession",
            title: "新建会话",
            icon: NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .bold)),
            style: .primaryAccent,
            tooltip: "新建 SSH / SFTP / FTP 会话（右键可直选协议）"
        )
        newSessionButton.compactTitleText = "新建"

        localTerminalButton = ModernToolbarButton(
            identifier: "modernToolbar.local",
            title: "本地",
            style: .surface,
            tooltip: "新建本机终端标签"
        )
        localTerminalButton.badgeMonospaceText = ">_"

        filesButton = ModernToolbarButton(
            identifier: "modernToolbar.files",
            title: "SFTP",
            icon: NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil),
            style: .surface,
            tooltip: "文件管理：使用当前 SSH 连接打开 SFTP，或选择其他 SFTP / FTP 会话"
        )

        splitMenuButton = ModernToolbarButton(
            identifier: "modernToolbar.split",
            title: "分屏",
            icon: WorkspaceToolbarIcon.split.image,
            style: .capsuleSegment,
            showsChevron: true,
            tooltip: "终端分屏：左右分屏、上下分屏、放大当前分屏"
        )
        viewLayoutButton = ModernToolbarButton(
            identifier: "modernToolbar.viewLayout",
            title: "视图",
            icon: WorkspaceToolbarIcon.paneArrangement.image,
            style: .capsuleSegment,
            showsChevron: true,
            tooltip: "多会话同屏排列与命名标签组管理"
        )
        layoutCapsule = ModernCapsuleGroupView(items: [splitMenuButton, viewLayoutButton])

        findButton = ModernToolbarButton(
            identifier: "modernToolbar.find",
            icon: WorkspaceToolbarIcon.search.image,
            style: .capsuleSegment,
            tooltip: "在当前终端内搜索（含历史记录）"
        )
        toolsButton = ModernToolbarButton(
            identifier: "modernToolbar.tools",
            icon: WorkspaceToolbarIcon.tools.image,
            style: .capsuleSegment,
            showsChevron: true,
            tooltip: "运维工具箱：日志录制、同步输入、撰写窗、快速命令与突出显示"
        )
        sessionToolsCapsule = ModernCapsuleGroupView(items: [findButton, propertiesControl, toolsButton])

        activeRecordPill = ModernToolbarButton(
            identifier: "modernToolbar.activeRecord",
            title: "记录中",
            icon: WorkspaceToolbarIcon.stopRecording.image,
            style: .alertPill(NSColor(srgbRed: 0.94, green: 0.42, blue: 0.42, alpha: 1)),
            tooltip: "点击停止记录当前终端日志"
        )
        activeRecordPill.isHidden = true

        activeSyncInputPill = ModernToolbarButton(
            identifier: "modernToolbar.activeSyncInput",
            title: "同步输入",
            icon: NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil),
            style: .alertPill(NSColor(srgbRed: 0.90, green: 0.73, blue: 0.36, alpha: 1)),
            tooltip: "点击停止多会话同步输入"
        )
        activeSyncInputPill.isHidden = true

        mcpButton = ModernToolbarButton(
            identifier: "modernToolbar.mcp",
            title: "MCP",
            icon: WorkspaceToolbarIcon.mcp.image,
            style: .surface,
            tooltip: "MCP 控制中心"
        )
        mcpButton.compactTitleText = "MCP"

        proxyButton = ModernToolbarButton(
            identifier: "modernToolbar.proxy",
            icon: WorkspaceToolbarIcon.proxy.image,
            style: .capsuleSegment,
            tooltip: "全局代理"
        )
        syncButton = ModernToolbarButton(
            identifier: "modernToolbar.sync",
            icon: SyncStatusPresentation(sync: nil).image,
            style: .capsuleSegment,
            tooltip: "多设备配置同步"
        )
        updatePill = ModernToolbarButton(
            identifier: "modernToolbar.updateReady",
            title: "新版本",
            icon: WorkspaceToolbarIcon.installUpdate.image,
            style: .alertPill(WorkspaceVisualTheme.carbonSignal.accentColor),
            tooltip: "更新已下载，点击确认安装并重启 OShell"
        )
        updatePill.compactTitleText = "更新"
        updatePill.isHidden = true

        settingsButton = ModernToolbarButton(
            identifier: "modernToolbar.settings",
            icon: WorkspaceToolbarIcon.settings.image,
            style: .capsuleSegment,
            tooltip: "偏好设置（右键可检查更新）"
        )
        systemCapsule = ModernCapsuleGroupView(items: [proxyButton, syncButton, settingsButton])

        super.init(frame: .zero)
        identifier = .init("workspace.modernHeaderToolbar")
        wantsLayer = true
        clipsToBounds = true
        leftDivider.vertical = true

        [
            sidebarButton, catalogButton, leftDivider, newSessionButton, localTerminalButton, filesButton,
            quickOmnibar,
            activeRecordPill, activeSyncInputPill,
            layoutCapsule, sessionToolsCapsule, mcpButton, updatePill, systemCapsule
        ].forEach { addSubview($0) }

        wireActions()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func wireActions() {
        sidebarButton.onClick = { [weak self] in self?.workspace?.toggleSessionSidebar() }
        catalogButton.onClick = { [weak self] in self?.workspace?.showSessionManager() }
        newSessionButton.onClick = { [weak self] in self?.workspace?.newSession() }
        newSessionButton.contextMenuProvider = { [weak self] in self?.workspace?.buildNewSessionProtocolMenu() }
        localTerminalButton.onClick = { [weak self] in self?.workspace?.newLocal() }
        filesButton.onClick = { [weak self] in self?.workspace?.showFiles() }

        quickOmnibar.onOpenSwitcher = { [weak self] in self?.workspace?.showQuickSessionSwitcher() }
        quickOmnibar.quickMenuProvider = { [weak self] in self?.workspace?.quickConnectPopupMenu() }

        splitMenuButton.menuProvider = { [weak self] in self?.workspace?.splitPopupMenu() }
        viewLayoutButton.menuProvider = { [weak self] in self?.workspace?.buildUnifiedViewLayoutMenu() }

        findButton.onClick = { [weak self] in self?.workspace?.findInTerminal() }
        propertiesControl.onEditCurrent = { [weak self] in self?.workspace?.editCurrentSessionProfile() }
        propertiesControl.menuProvider = { [weak self] in
            guard let ws = self?.workspace else { return nil }
            ws.sessionPropertiesControl.refreshMenu()
            return ws.sessionPropertiesControl.propertiesMenu
        }
        toolsButton.menuProvider = { [weak self] in self?.workspace?.buildModernToolsMenu() }

        activeRecordPill.onClick = { [weak self] in self?.workspace?.toggleLogging() }
        activeSyncInputPill.onClick = { [weak self] in self?.workspace?.stopSyncInput() }

        mcpButton.onClick = { [weak self] in self?.workspace?.toggleAIAssistant() }
        proxyButton.onClick = { [weak self] in self?.workspace?.toggleGlobalProxy() }
        proxyButton.contextMenuProvider = { [weak self] in self?.workspace?.globalProxyButton.menu }
        syncButton.onClick = { [weak self] in self?.workspace?.showSyncStatus() }
        updatePill.onClick = { [weak self] in self?.workspace?.checkForUpdates() }
        settingsButton.onClick = { [weak self] in self?.workspace?.showPreferences() }
        settingsButton.contextMenuProvider = { [weak self] in
            guard let ws = self?.workspace else { return nil }
            let menu = NSMenu(); menu.autoenablesItems = false
            let prefs = menu.addItem(withTitle: "偏好设置…", action: #selector(WorkspaceController.showPreferences), keyEquivalent: "")
            prefs.target = ws
            let check = menu.addItem(withTitle: "检查更新…", action: #selector(WorkspaceController.checkForUpdates), keyEquivalent: "")
            check.target = ws
            check.isEnabled = ws.isSecurityUnlocked && ws.appUpdater.canCheck
            return menu
        }
    }

    func isDraggableBackgroundHit(at windowPoint: NSPoint) -> Bool {
        let local = convert(windowPoint, from: nil)
        guard bounds.contains(local) else { return false }
        guard let target = hitTest(superview?.convert(local, from: self) ?? local) else { return false }
        return target === self || target === leftDivider
    }

    func refresh() {
        guard let ws = workspace else { return }
        let theme = WorkspaceVisualThemePreferences.current
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let unlocked = ws.isSecurityUnlocked && !ws.loadFailed

        filesButton.iconTintOverride = theme.directoryFolderColor(dark: dark)
        localTerminalButton.iconTintOverride = theme.readableAccentColor(dark: dark)

        sidebarButton.isEnabled = unlocked
        sidebarButton.isActiveToggle = ws.sessionSidebarVisible
        catalogButton.isEnabled = unlocked
        newSessionButton.isEnabled = unlocked
        localTerminalButton.isEnabled = unlocked
        filesButton.isEnabled = unlocked

        quickOmnibar.isEnabled = unlocked
        let switchHint = ShortcutRuntime.hint(.quickSwitch)
        quickOmnibar.shortcutBadge = switchHint.isEmpty ? "⌥⌘O" : switchHint

        splitMenuButton.isEnabled = ws.splitButton.isEnabled
        let hasTabsOrGroups = !ws.tabs.isEmpty || ws.customTabLayout != nil
        viewLayoutButton.isEnabled = unlocked
        let hiddenUnread = ws.customTabLayout?.groups.filter { group in
            group.isHidden && ws.tabs.contains { group.tabs.contains($0.id) && $0.hasUnreadOutput }
        }.count ?? 0
        viewLayoutButton.statusDotColor = hiddenUnread > 0 ? theme.statusWarningColor(dark: dark) : nil
        viewLayoutButton.isActiveToggle = ws.customTabLayout != nil || (hasTabsOrGroups && ws.arrangement != .tabs)
        viewLayoutButton.toolTip = hiddenUnread > 0
            ? "\(hiddenUnread) 个隐藏标签组有新输出；点击管理视图排列与标签组"
            : "多会话同屏排列与命名标签组管理"

        findButton.isEnabled = unlocked && ws.selectedTab != nil
        findButton.toolTip = "搜索终端 · " + ShortcutRuntime.hint(.find)
        propertiesControl.isEnabled = unlocked
        propertiesControl.canEditCurrent = ws.canEditCurrentSessionProfile
        propertiesControl.toolTip = ws.canEditCurrentSessionProfile
            ? "点击左侧直接编辑当前 SSH 会话属性（\(ws.selectedTab?.activePane.profile.name ?? "")），点击箭头选择默认或其他会话"
            : "选择默认会话属性或编辑任意已保存会话属性"
        toolsButton.isEnabled = unlocked

        let isLogging = ws.selectedTab?.activePane.isLogging == true
        activeRecordPill.isHidden = !isLogging
        activeRecordPill.style = .alertPill(theme.statusErrorColor(dark: dark))

        let syncingInput = !ws.syncTargets.isEmpty && !ws.syncIndicator.isHidden
        activeSyncInputPill.isHidden = !syncingInput
        if syncingInput {
            activeSyncInputPill.titleText = ws.syncIndicator.stringValue
            activeSyncInputPill.style = .alertPill(theme.statusWarningColor(dark: dark))
        }

        // MCP status
        let pendingApprovals = ws.inputPanes.filter { AgentCoordinator.shared.current($0.id)?.state == "pending_approval" }.count
        mcpButton.isEnabled = unlocked
        if pendingApprovals > 0 {
            mcpButton.titleText = "MCP · \(pendingApprovals)"
            mcpButton.compactTitleText = "MCP·\(pendingApprovals)"
            mcpButton.style = .alertPill(theme.statusWarningColor(dark: dark))
            mcpButton.isActiveToggle = false
            mcpButton.statusDotColor = nil
        } else {
            mcpButton.titleText = "MCP"
            mcpButton.compactTitleText = "MCP"
            mcpButton.style = .surface
            mcpButton.isActiveToggle = ws.aiButton.state == .on || ws.agentAuthorization.active
            mcpButton.statusDotColor = ws.agentAuthorization.active ? theme.statusConnectedColor(dark: dark) : nil
        }
        mcpButton.toolTip = ws.aiButton.toolTip

        // Global Proxy
        proxyButton.isEnabled = ws.globalProxyButton.isEnabled
        proxyButton.iconImage = ws.globalProxyButton.image
        proxyButton.isActiveToggle = ws.globalProxyButton.state == .on
        proxyButton.iconTintOverride = ws.globalProxyButton.state == .on
            ? (ws.globalProxyButton.contentTintColor == .systemOrange ? theme.statusWarningColor(dark: dark) : theme.readableAccentColor(dark: dark))
            : nil
        proxyButton.toolTip = ws.globalProxyButton.toolTip

        // Sync Status
        let syncPres = ws.syncStatusButton.presentation
        syncButton.isEnabled = ws.syncStatusButton.isEnabled
        syncButton.iconImage = syncPres.image
        syncButton.toolTip = ws.syncStatusButton.toolTip

        // Dynamic Update Pill: ONLY visible when an update has been downloaded and awaits installation!
        let hasPendingUpdate = ws.appUpdater.hasPendingInstallation
        updatePill.isHidden = !hasPendingUpdate
        if hasPendingUpdate {
            updatePill.style = .alertPill(theme.accentColor)
            updatePill.isEnabled = unlocked && ws.appUpdater.canCheck
            updatePill.toolTip = ws.updateButton.toolTip
        }

        settingsButton.isEnabled = unlocked
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let W = bounds.width
        let H = bounds.height
        guard W > 0, H > 0 else { return }

        let inFullScreen = window?.styleMask.contains(.fullScreen) == true
        let leftInset: CGFloat = inFullScreen ? 12 : 76
        let rightInset: CGFloat = 10
        let controlH: CGFloat = 26
        let midY = round((H - controlH) / 2)

        // Smooth responsive label tiers — toolbar NEVER collapses to 0 height!
        let showWideLabels = W >= 1160
        let showMediumLabels = W >= 1020
        let showNewFullLabel = W >= 880

        catalogButton.showsLabel = W >= 1080
        newSessionButton.showsLabel = showNewFullLabel
        localTerminalButton.showsLabel = showMediumLabels
        filesButton.showsLabel = showMediumLabels
        splitMenuButton.showsLabel = showWideLabels
        viewLayoutButton.showsLabel = showWideLabels
        activeRecordPill.showsLabel = W >= 980
        activeSyncInputPill.showsLabel = W >= 1040
        updatePill.showsLabel = W >= 960
        mcpButton.compactTitleText = nil
        mcpButton.showsLabel = W >= 860

        // 1. Layout Left Zone
        var lx = leftInset
        let gap: CGFloat = W >= 960 ? 6 : 4

        let sbW: CGFloat = 28
        sidebarButton.frame = NSRect(x: lx, y: midY, width: sbW, height: controlH)
        lx += sbW + gap

        let catW = catalogButton.preferredWidth()
        catalogButton.frame = NSRect(x: lx, y: midY, width: catW, height: controlH)
        lx += catW + gap

        leftDivider.frame = NSRect(x: lx, y: round((H - 14) / 2), width: 1, height: 14)
        lx += 1 + gap

        let newW = newSessionButton.preferredWidth()
        newSessionButton.frame = NSRect(x: lx, y: midY, width: newW, height: controlH)
        lx += newW + gap

        let locW = localTerminalButton.preferredWidth()
        localTerminalButton.frame = NSRect(x: lx, y: midY, width: locW, height: controlH)
        lx += locW + gap

        let fileW = filesButton.preferredWidth()
        filesButton.frame = NSRect(x: lx, y: midY, width: fileW, height: controlH)
        lx += fileW

        // 2. Layout Right Zone (from right edge inward)
        var rx = W - rightInset

        let sysW = systemCapsule.sizeAndLayout(itemWidths: [27, 27, 27], height: controlH)
        rx -= sysW
        systemCapsule.frame = NSRect(x: rx, y: midY, width: sysW, height: controlH)

        if !updatePill.isHidden {
            let upW = updatePill.preferredWidth()
            rx -= (gap + upW)
            updatePill.frame = NSRect(x: rx, y: midY, width: upW, height: controlH)
        } else {
            updatePill.frame = .zero
        }

        let mcpW = mcpButton.preferredWidth()
        rx -= (gap + mcpW)
        mcpButton.frame = NSRect(x: rx, y: midY, width: mcpW, height: controlH)

        let toolsW = sessionToolsCapsule.sizeAndLayout(
            itemWidths: [27, 43, toolsButton.preferredWidth()],
            height: controlH
        )
        rx -= (gap + toolsW)
        sessionToolsCapsule.frame = NSRect(x: rx, y: midY, width: toolsW, height: controlH)

        let layoutW = layoutCapsule.sizeAndLayout(
            itemWidths: [splitMenuButton.preferredWidth(), viewLayoutButton.preferredWidth()],
            height: controlH
        )
        rx -= (gap + layoutW)
        layoutCapsule.frame = NSRect(x: rx, y: midY, width: layoutW, height: controlH)

        if !activeSyncInputPill.isHidden {
            let syncInW = activeSyncInputPill.preferredWidth()
            if rx - gap - syncInW > lx + 140 {
                rx -= (gap + syncInW)
                activeSyncInputPill.frame = NSRect(x: rx, y: midY, width: syncInW, height: controlH)
            } else {
                activeSyncInputPill.frame = .zero
            }
        } else {
            activeSyncInputPill.frame = .zero
        }

        if !activeRecordPill.isHidden {
            let recW = activeRecordPill.preferredWidth()
            if rx - gap - recW > lx + 140 {
                rx -= (gap + recW)
                activeRecordPill.frame = NSRect(x: rx, y: midY, width: recW, height: controlH)
            } else {
                activeRecordPill.frame = .zero
            }
        } else {
            activeRecordPill.frame = .zero
        }

        // 3. Layout Center Quick Connect Omnibar (centered on window when space permits, gracefully clamped between lx & rx)
        let minMargin: CGFloat = W >= 960 ? 12 : 7
        let availMinX = lx + minMargin
        let availMaxX = rx - minMargin
        let availWidth = max(0, availMaxX - availMinX)
        let omniH: CGFloat = 27
        let omniY = round((H - omniH) / 2)

        if availWidth >= 68 {
            let desiredOmniW = min(320, max(136, round(W * 0.25)))
            let omniW = min(desiredOmniW, availWidth)
            let centeredX = round((W - omniW) / 2)
            let omniX = min(max(availMinX, centeredX), availMaxX - omniW)
            quickOmnibar.isHidden = false
            quickOmnibar.frame = NSRect(x: omniX, y: omniY, width: omniW, height: omniH)
        } else {
            quickOmnibar.isHidden = true
            quickOmnibar.frame = .zero
        }

        (window as? WorkspaceWindow)?.alignFusedTrafficLights()
    }
}

extension WorkspaceController {
    func quickConnectPopupMenu() -> NSMenu? {
        buildQuickConnectMenu(includePullDownTitle: false)
    }

    func splitPopupMenu() -> NSMenu? {
        refreshToolbarActions()
        guard let source = splitButton.menu else { return nil }
        let menu = NSMenu(); menu.autoenablesItems = false
        for item in source.items.dropFirst() {
            if let copy = item.copy() as? NSMenuItem {
                copy.isEnabled = splitButton.isEnabled && validateMenuItem(copy)
                menu.addItem(copy)
            }
        }
        return menu
    }

    func buildNewSessionProtocolMenu() -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        let ssh = menu.addItem(withTitle: "新建 SSH 会话…", action: #selector(newSession), keyEquivalent: "")
        ssh.target = self; ssh.isEnabled = isSecurityUnlocked
        let local = menu.addItem(withTitle: "新建本地终端", action: #selector(newLocal), keyEquivalent: "")
        local.target = self; local.isEnabled = isSecurityUnlocked
        let sftp = menu.addItem(withTitle: "打开 SFTP / FTP 文件管理…", action: #selector(showFiles), keyEquivalent: "")
        sftp.target = self; sftp.isEnabled = isSecurityUnlocked
        return menu
    }

    /// Consolidates the former 3 layout dropdowns (Tab Groups + Shared-Tab Split Arrangement + Independent Group Arrangement)
    /// into one clean, structured menu with clear section headers and active checkmarks.
    func buildUnifiedViewLayoutMenu() -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        let canArrange = isSecurityUnlocked && (!tabs.isEmpty || customTabLayout != nil)

        let s1 = menu.addItem(withTitle: "多会话同屏排列", action: nil, keyEquivalent: "")
        s1.isEnabled = false
        for mode in TabArrangement.allCases {
            let item = menu.addItem(withTitle: mode.title, action: #selector(changeSplitArrangement(_:)), keyEquivalent: "")
            item.tag = mode.rawValue
            item.target = self
            item.toolTip = mode.hint
            item.isEnabled = canArrange
            item.state = (customTabLayout == nil && arrangement == mode) ? .on : .off
        }

        let groupArrangeItem = NSMenuItem(title: "拆分为独立标签组并排", action: nil, keyEquivalent: "")
        let groupSub = NSMenu(); groupSub.autoenablesItems = false
        for mode in TabArrangement.allCases {
            let item = groupSub.addItem(withTitle: mode.title, action: #selector(changeArrangement(_:)), keyEquivalent: "")
            item.tag = mode.rawValue
            item.target = self
            item.toolTip = mode.hint
            item.isEnabled = canArrange
            item.state = (customTabLayout != nil && arrangement == mode) ? .on : .off
        }
        groupArrangeItem.submenu = groupSub
        groupArrangeItem.isEnabled = canArrange
        menu.addItem(groupArrangeItem)

        menu.addItem(.separator())
        let s2 = menu.addItem(withTitle: "命名标签组", action: nil, keyEquivalent: "")
        s2.isEnabled = false
        let create = menu.addItem(withTitle: "新建标签组…", action: #selector(newNamedTabGroup), keyEquivalent: "")
        create.target = self
        create.isEnabled = isSecurityUnlocked

        if let root = customTabLayout {
            for group in root.groups {
                let unread = tabs.contains { group.tabs.contains($0.id) && $0.hasUnreadOutput }
                let title = groupName(group.id) + "（\(group.tabs.count)）" + (group.isHidden ? " · 隐藏" : "") + (unread ? " ●" : "")
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                item.state = group.isHidden ? .off : .on
                item.submenu = tabGroupContextMenu(group.id)
            }
            let showAll = menu.addItem(withTitle: "显示全部标签组", action: #selector(showAllTabGroups), keyEquivalent: "")
            showAll.target = self
            showAll.isEnabled = isSecurityUnlocked
        }
        return menu
    }

    func buildModernToolsMenu() -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        let isLogging = selectedTab?.activePane.isLogging == true
        let recordItem = menu.addItem(
            withTitle: isLogging ? "停止记录终端日志" : "记录终端日志…",
            action: #selector(toggleLogging),
            keyEquivalent: ""
        )
        recordItem.target = self
        recordItem.image = NSImage(systemSymbolName: isLogging ? "stop.circle.fill" : "record.circle", accessibilityDescription: nil)
        recordItem.isEnabled = validateMenuItem(recordItem)

        menu.addItem(.separator())
        for (title, symbol, action) in [
            ("撰写窗", "square.and.pencil", #selector(toggleComposer)),
            ("快速命令管理器…", "list.bullet.rectangle", #selector(showQuickCommands)),
            ("突出显示集…", "highlighter", #selector(showHighlights)),
            ("同步输入…", "keyboard", #selector(configureSyncInput)),
            ("停止同步输入", "stop.circle", #selector(stopSyncInput))
        ] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            item.isEnabled = validateMenuItem(item)
        }

        menu.addItem(.separator())
        for (title, symbol, action) in [
            ("会话目录侧栏", "sidebar.left", #selector(toggleSessionSidebar)),
            ("快捷链接栏", "link", #selector(toggleSessionLinkBar)),
            ("快速发送栏", "paperplane", #selector(toggleQuickSendBar)),
            ("专注全屏", "arrow.up.left.and.arrow.down.right", #selector(toggleFocusFullscreen)),
            ("全心专注", "viewfinder", #selector(toggleDeepFocus))
        ] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            item.isEnabled = validateMenuItem(item)
        }
        return menu
    }
}
