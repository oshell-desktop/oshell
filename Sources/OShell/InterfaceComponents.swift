// SPDX-License-Identifier: GPL-3.0-only
import AppKit

class ActionButton: NSButton {
    private let handler: () -> Void
    private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
    private var hoverTracking: NSTrackingArea?
    init(_ title: String, action: @escaping () -> Void) {
        handler = action; super.init(frame: .zero); self.title = title; bezelStyle = .rounded; target = self; self.action = #selector(run)
    }
    convenience init(_ title: String, target: AnyObject?, action: Selector?) {
        self.init(title, action: {})
        self.target = target
        self.action = action
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
    override func updateTrackingAreas() {
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); hoverTracking = area
        super.updateTrackingAreas()
    }
    override var alignmentRectInsets: NSEdgeInsets {
        (WorkspaceVisualThemePreferences.current != .classic && isBordered && !(self is AppAccentButton))
            ? NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            : super.alignmentRectInsets
    }
    override func mouseEntered(with event: NSEvent) { isHovered = isEnabled }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic, isBordered, !(self is AppAccentButton) else {
            super.draw(dirtyRect)
            return
        }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let dy: CGFloat = bounds.height >= 28 ? 2.0 : 0.5
        let rect = bounds.insetBy(dx: 0.5, dy: dy)
        guard rect.width > 4, rect.height > 4 else { super.draw(dirtyRect); return }
        let base = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
        let fill: NSColor
        if !isEnabled {
            fill = base.withAlphaComponent(0.45)
        } else if isHighlighted {
            fill = base.blended(withFraction: 0.16, of: theme.accentColor) ?? base
        } else if isHovered {
            fill = base.blended(withFraction: 0.08, of: dark ? .white : .black) ?? base
        } else {
            fill = base
        }
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        fill.setFill(); path.fill()
        let border = (isEnabled && (isHighlighted || isHovered))
            ? theme.accentColor.withAlphaComponent(isHighlighted ? 0.45 : 0.26)
            : (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.10 : 0.11)
        border.setStroke(); path.lineWidth = 1; path.stroke()

        let fg = isEnabled ? theme.primaryTextColor(dark: dark) : theme.secondaryTextColor(dark: dark).withAlphaComponent(0.55)
        let labelFont = font ?? .systemFont(ofSize: 12, weight: .regular)
        let textSize = (title as NSString).size(withAttributes: [.font: labelFont])
        var contentWidth = textSize.width
        var symbolImage: NSImage?
        if let baseImg = image, imagePosition != .noImage {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
                .applying(.init(paletteColors: [fg]))
            symbolImage = baseImg.withSymbolConfiguration(cfg) ?? baseImg
            if let s = symbolImage {
                contentWidth += (title.isEmpty ? 0 : 5) + s.size.width
            }
        }
        var curX = rect.midX - contentWidth / 2
        if let s = symbolImage {
            let imgRect = NSRect(x: curX, y: rect.midY - s.size.height / 2, width: s.size.width, height: s.size.height)
            s.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: isEnabled ? 0.95 : 0.45, respectFlipped: true, hints: nil)
            curX += s.size.width + 5
        }
        if !title.isEmpty {
            let textRect = NSRect(x: curX, y: rect.midY - textSize.height / 2, width: ceil(textSize.width) + 2, height: ceil(textSize.height))
            (title as NSString).draw(in: textRect, withAttributes: [.font: labelFont, .foregroundColor: fg])
        }
    }
}
/// Native, appearance-aware surfaces; no bitmap backgrounds or extra render loops.
final class AppCard: InterfaceSurfaceView {
    let content = NSStackView()
    init() {
        super.init(frame: .zero)
        layer?.cornerRadius = 10
        content.orientation = .vertical; content.alignment = .leading; content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false; addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let theme = WorkspaceVisualThemePreferences.current
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if theme == .classic {
                layer?.cornerRadius = 12
                layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
                layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.18).cgColor
                layer?.borderWidth = 0.5
            } else {
                layer?.cornerRadius = 10
                layer?.backgroundColor = (theme.cardSurface(dark: dark) ?? .controlBackgroundColor).cgColor
                layer?.borderColor = theme.dividerColor(dark: dark).cgColor
                layer?.borderWidth = 1
            }
        }
    }
    func add(_ view: NSView) { AppUI.add(view, to: content) }
}

/// An explicit accent action without a Return shortcut: terminal Return must
/// never grant access or approve a command merely because this panel is open.
final class AppAccentButton: ActionButton {
    override init(_ title: String, action: @escaping () -> Void) {
        super.init(title, action: action)
        isBordered = false; contentTintColor = .white
    }
    convenience init(_ title: String, target: AnyObject?, action: Selector?) {
        self.init(title, action: {})
        self.target = target
        self.action = action
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { false }
    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width + 20, height: max(28, size.height))
    }
    override var isEnabled: Bool {
        didSet { contentTintColor = isEnabled ? .white : .disabledControlTextColor; needsDisplay = true }
    }
    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic else {
            let color: NSColor = isEnabled ? .controlAccentColor : .quaternaryLabelColor
            (isEnabled && isHighlighted ? color.withAlphaComponent(0.75) : color).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).fill()
            super.draw(dirtyRect)
            return
        }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let rect = bounds.insetBy(dx: 0.5, dy: 1)
        let baseFill = theme.primaryActionFill(dark: dark)
        let fill: NSColor
        if !isEnabled {
            fill = (theme.elevatedControlSurface(dark: dark) ?? .quaternaryLabelColor).withAlphaComponent(0.7)
        } else if isHighlighted {
            fill = baseFill.blended(withFraction: 0.18, of: .black) ?? baseFill
        } else {
            fill = baseFill
        }
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        fill.setFill(); path.fill()
        if isEnabled {
            NSColor.white.withAlphaComponent(dark ? 0.18 : 0.22).setStroke()
            path.lineWidth = 0.75; path.stroke()
        }
        let fg = isEnabled ? theme.accentForegroundColor(dark: dark) : theme.secondaryTextColor(dark: dark).withAlphaComponent(0.55)
        let labelFont = font ?? .systemFont(ofSize: 12, weight: .semibold)
        let textSize = (title as NSString).size(withAttributes: [.font: labelFont])
        let textRect = NSRect(
            x: rect.midX - textSize.width / 2,
            y: rect.midY - textSize.height / 2,
            width: ceil(textSize.width) + 2,
            height: ceil(textSize.height)
        )
        (title as NSString).draw(in: textRect, withAttributes: [.font: labelFont, .foregroundColor: fg])
    }
}

/// Minimalist horizontal tab switcher for tabbed modal forms (SessionEditor, SessionDefaultsEditor, ThirdPartyImportPreview).
final class ThemedTabSwitcherBar: NSView, NSTabViewDelegate {
    private final class SegmentButton: NSButton {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            isBordered = false
            setButtonType(.momentaryChange)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var intrinsicContentSize: NSSize {
            let textFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let w = ceil((title as NSString).size(withAttributes: [.font: textFont]).width) + 22
            return NSSize(width: max(54, w), height: 28)
        }
        override func draw(_ dirtyRect: NSRect) {
            let theme = WorkspaceVisualThemePreferences.current
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let active = state == .on
            let rect = bounds.insetBy(dx: 1, dy: 2)
            if active {
                let fill = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
                let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
                fill.setFill(); path.fill()
                theme.accentColor.withAlphaComponent(dark ? 0.32 : 0.28).setStroke()
                path.lineWidth = 1; path.stroke()
                let underline = NSRect(x: rect.minX + 8, y: bounds.maxY - 3.5, width: max(12, rect.width - 16), height: 2)
                theme.accentColor.setFill()
                NSBezierPath(roundedRect: underline, xRadius: 1, yRadius: 1).fill()
            } else if isHighlighted {
                (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.06).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            let fg = active ? theme.primaryTextColor(dark: dark) : theme.secondaryTextColor(dark: dark)
            let labelFont = NSFont.systemFont(ofSize: 12, weight: active ? .semibold : .regular)
            let size = (title as NSString).size(withAttributes: [.font: labelFont])
            let textRect = NSRect(
                x: bounds.midX - size.width / 2,
                y: bounds.midY - size.height / 2,
                width: ceil(size.width) + 2,
                height: ceil(size.height)
            )
            (title as NSString).draw(in: textRect, withAttributes: [.font: labelFont, .foregroundColor: fg])
        }
    }

    private weak var tabView: NSTabView?
    private weak var forwardedDelegate: NSTabViewDelegate?
    private let stack = NSStackView()
    private var buttons = [SegmentButton]()

    init(tabView: NSTabView) {
        self.tabView = tabView
        self.forwardedDelegate = tabView.delegate
        super.init(frame: NSRect(x: 0, y: 0, width: max(320, tabView.frame.width), height: 32))
        wantsLayer = true
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 28)
        ])
        tabView.delegate = self
        rebuildSegments()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let well = theme.insetWellSurface(dark: dark) ?? .textBackgroundColor
        let track = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        well.setFill(); track.fill()
        theme.dividerColor(dark: dark).setStroke()
        track.lineWidth = 1; track.stroke()
    }

    func rebuildSegments() {
        guard let tabView else { return }
        buttons.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        buttons.removeAll()
        for (index, item) in tabView.tabViewItems.enumerated() {
            let btn = SegmentButton(frame: .zero)
            btn.title = item.label
            btn.tag = index
            btn.target = self
            btn.action = #selector(selectSegment(_:))
            btn.state = (tabView.selectedTabViewItem === item) ? .on : .off
            stack.addArrangedSubview(btn)
            buttons.append(btn)
        }
        needsDisplay = true
    }

    private func syncSelection() {
        guard let tabView else { return }
        for (index, btn) in buttons.enumerated() where tabView.tabViewItems.indices.contains(index) {
            btn.state = (tabView.tabViewItems[index] === tabView.selectedTabViewItem) ? .on : .off
            btn.needsDisplay = true
        }
    }

    @objc private func selectSegment(_ sender: NSButton) {
        guard let tabView, tabView.tabViewItems.indices.contains(sender.tag) else { return }
        tabView.selectTabViewItem(at: sender.tag)
        syncSelection()
    }

    func tabView(_ tabView: NSTabView, shouldSelect tabViewItem: NSTabViewItem?) -> Bool {
        forwardedDelegate?.tabView?(tabView, shouldSelect: tabViewItem) ?? true
    }

    func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        forwardedDelegate?.tabView?(tabView, willSelect: tabViewItem)
    }

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        syncSelection()
        forwardedDelegate?.tabView?(tabView, didSelect: tabViewItem)
    }

    func tabViewDidChangeNumberOfTabViewItems(_ tabView: NSTabView) {
        rebuildSegments()
        forwardedDelegate?.tabViewDidChangeNumberOfTabViewItems?(tabView)
    }
}

enum AppUI {
    static func formCard(_ view: NSView) -> NSView {
        guard !(view is AppCard), view.frame.height >= 120, view.frame.width > 0 else { return view }
        let theme = WorkspaceVisualThemePreferences.current
        if theme != .classic {
            if let tabs = view as? NSTabView, tabs.tabViewType != .noTabsNoBorder {
                let size = tabs.frame.size
                let card = AppCard()
                tabs.tabViewType = .noTabsNoBorder
                let switcher = ThemedTabSwitcherBar(tabView: tabs)
                switcher.heightAnchor.constraint(equalToConstant: 32).isActive = true
                tabs.heightAnchor.constraint(equalToConstant: size.height).isActive = true
                card.frame.size = NSSize(width: size.width + 28, height: size.height + 42 + 28)
                card.add(switcher)
                card.add(tabs)
                return card
            } else if view.subviews.count == 1, let tabs = view.subviews.first as? NSTabView, tabs.tabViewType != .noTabsNoBorder {
                let size = view.frame.size
                let card = AppCard()
                tabs.tabViewType = .noTabsNoBorder
                let switcher = ThemedTabSwitcherBar(tabView: tabs)
                switcher.heightAnchor.constraint(equalToConstant: 32).isActive = true
                view.heightAnchor.constraint(equalToConstant: size.height).isActive = true
                card.frame.size = NSSize(width: size.width + 28, height: size.height + 42 + 28)
                card.add(switcher)
                card.add(view)
                return card
            }
        }
        let size = view.frame.size
        let card = AppCard()
        card.frame.size = NSSize(width: size.width + 28, height: size.height + 28)
        view.heightAnchor.constraint(equalToConstant: size.height).isActive = true
        card.add(view)
        return card
    }
    /// Styling stays local to presentation: no key equivalents, targets or data are changed.
    static func styleScrollSurface(_ scroll: NSScrollView) {
        scroll.borderType = .noBorder; scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        let theme = WorkspaceVisualThemePreferences.current
        let dark = scroll.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if theme == .classic {
            scroll.layer?.cornerRadius = 10
            scroll.layer?.borderWidth = 0
            if let table = scroll.documentView as? NSTableView {
                table.usesAlternatingRowBackgroundColors = true
                for column in table.tableColumns { column.headerCell.font = .systemFont(ofSize: 11, weight: .medium) }
            }
        } else {
            scroll.layer?.cornerRadius = 8
            scroll.drawsBackground = false
            scroll.contentView.drawsBackground = true
            scroll.contentView.backgroundColor = theme.dynamicInsetWellSurface
            scroll.layer?.borderWidth = 1
            scroll.layer?.borderColor = theme.dividerColor(dark: dark).cgColor
            if let table = scroll.documentView as? NSTableView {
                table.usesAlternatingRowBackgroundColors = false
                table.backgroundColor = theme.dynamicInsetWellSurface
                for column in table.tableColumns { column.headerCell.font = .systemFont(ofSize: 11, weight: .semibold) }
            }
        }
    }
    static func separator() -> NSView {
        let line = ThemedDividerView(); line.vertical = true
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 16).isActive = true
        return line
    }
    static func pageHeading(_ title: String, subtitle: String) -> NSStackView {
        let stack = NSStackView(views: [label(title, size: 20, weight: .semibold), label(subtitle, secondary: true)])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
        return stack
    }
    static func label(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    static func add(_ view: NSView, to stack: NSStackView) {
        view.translatesAutoresizingMaskIntoConstraints = false; stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    static func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views); row.alignment = .centerY; row.spacing = 8
        return row
    }
    static func heading(_ title: String, trailing: NSView? = nil) -> NSStackView {
        let title = label(title, size: 13, weight: .semibold)
        let row = self.row([title, NSView()] + (trailing.map { [$0] } ?? []))
        title.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        trailing?.setContentHuggingPriority(.required, for: .horizontal)
        return row
    }
    static func button(_ title: String, symbol: String? = nil, primary: Bool = false, action: @escaping () -> Void) -> ActionButton {
        let button: ActionButton = primary ? AppAccentButton(title, action: action) : ActionButton(title, action: action)
        button.font = .systemFont(ofSize: 12, weight: primary ? .semibold : .regular)
        button.controlSize = .regular
        if let symbol, !primary { button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); button.imagePosition = .imageLeading }
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }
    static func code(_ text: String, height: CGFloat) -> NSScrollView {
        let (scroll, editor) = textEditor(text, editable: false)
        editor.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        editor.isRichText = false; editor.textContainerInset = NSSize(width: 8, height: 8)
        scroll.borderType = .noBorder; scroll.hasHorizontalScroller = false; scroll.autohidesScrollers = true
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }
}
