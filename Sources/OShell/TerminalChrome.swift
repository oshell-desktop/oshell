// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit

enum TerminalChrome {
    static var accent: NSColor { WorkspaceVisualThemePreferences.current.accentColor }
    static var flame: NSColor { accent }
}

/// Crisp 1pt hairline divider honoring the active workspace visual theme.
final class ThemedDividerView: NSView {
    var vertical = false { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var customColor: NSColor? { didSet { needsDisplay = true } }
    override var wantsUpdateLayer: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: NSSize {
        vertical ? NSSize(width: 1, height: NSView.noIntrinsicMetric) : NSSize(width: NSView.noIntrinsicMetric, height: 1)
    }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let color = customColor ?? WorkspaceVisualThemePreferences.current.dividerColor(dark: dark)
            layer?.backgroundColor = color.cgColor
        }
    }
}

/// Unified table/outline selection row matching Carbon Signal & minimalist themes across all popups and managers.
class ThemedTableRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic else {
            super.drawSelection(in: dirtyRect)
            return
        }
        let rect = bounds.insetBy(dx: 3, dy: 1)
        guard rect.width > 4, rect.height > 4 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let accent = theme.accentColor
        let fillAlpha: CGFloat = isEmphasized ? (dark ? 0.20 : 0.13) : (dark ? 0.12 : 0.08)
        let strokeAlpha: CGFloat = isEmphasized ? (dark ? 0.44 : 0.30) : (dark ? 0.24 : 0.18)
        accent.withAlphaComponent(fillAlpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        accent.withAlphaComponent(strokeAlpha).setStroke()
        let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
        border.lineWidth = 1
        border.stroke()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        WorkspaceVisualThemePreferences.current == .classic ? super.interiorBackgroundStyle : .normal
    }
}

/// Interface content placed over a terminal-colored host must own its surface.
/// Resolve the dynamic color during layer updates without rasterizing a bitmap
/// the size of the view just to fill it with one color.
class InterfaceSurfaceView: NSView {
    var surfaceColor = NSColor.windowBackgroundColor {
        didSet { if oldValue != surfaceColor { needsDisplay = true } }
    }
    override var isOpaque: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = surfaceColor.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        func invalidate(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(invalidate)
        }
        invalidate(self)
    }
}

/// A quiet separator on the terminal's own background, independent of app theme.
class TerminalSplitView: NSSplitView {
    private var background = NSColor.black
    private var foreground = NSColor.white
    func applyChrome(background: NSColor, foreground: NSColor) {
        self.background = background; self.foreground = foreground
        wantsLayer = true; layer?.backgroundColor = background.cgColor; needsDisplay = true
    }
    override var dividerThickness: CGFloat { 1 }
    override func drawDivider(in rect: NSRect) {
        background.setFill(); NSBezierPath(rect: rect).fill()
        foreground.withAlphaComponent(0.12).setFill(); NSBezierPath(rect: rect).fill()
    }
}

final class TerminalFocusStripe: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.backgroundColor = TerminalChrome.accent.cgColor; isHidden = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func updateLayer() {
        layer?.backgroundColor = TerminalChrome.accent.cgColor
    }
    func refreshAccent() {
        needsDisplay = true
    }
}

extension WorkspaceController {
    func refreshTerminalChrome() {
        let scheme = configuration.preferences.colorScheme
        let background = NSColor(hex: scheme.background)!, foreground = NSColor(hex: scheme.foreground)!
        terminalHost.wantsLayer = true; terminalHost.layer?.backgroundColor = background.cgColor
        func apply(_ view: NSView) {
            if let split = view as? TerminalSplitView { split.applyChrome(background: background, foreground: foreground) }
            if let stripe = view as? TerminalFocusStripe { stripe.refreshAccent() }
            for child in view.subviews { apply(child) }
        }
        apply(terminalHost)
        // Hidden tabs and a temporarily detached zoom layout also retain the palette.
        for tab in tabs { apply(tab.layout.view) }
        applyWorkspaceVisualTheme()
    }
}
