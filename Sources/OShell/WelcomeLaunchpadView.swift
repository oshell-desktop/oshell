// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit
import OShellCore

/// Lightweight quick-launch card on the empty welcome page.
/// Intentionally subclasses NSView (not InterfaceSurfaceView) so welcome owns the single opaque surface.
final class WelcomeLaunchpadView: NSView {
    private final class LaunchRowButton: NSButton {
        let iconView = SessionListIconView()
        let nameLabel = NSTextField(labelWithString: "")
        let detailLabel = NSTextField(labelWithString: "")
        var profileID: UUID?
        private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
        private var hoverTracking: NSTrackingArea?
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            title = ""
            isBordered = false
            setButtonType(.momentaryChange)
            iconView.imageScaling = .scaleProportionallyDown
            nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
            nameLabel.lineBreakMode = .byTruncatingTail
            nameLabel.setContentCompressionResistancePriority(.defaultLow + 5, for: .horizontal)
            detailLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            detailLabel.textColor = .secondaryLabelColor
            detailLabel.lineBreakMode = .byTruncatingMiddle
            detailLabel.alignment = .right
            detailLabel.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
            for view in [iconView, nameLabel, detailLabel] {
                view.translatesAutoresizingMaskIntoConstraints = false
                addSubview(view)
            }
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: 32),
                iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 24),
                iconView.heightAnchor.constraint(equalToConstant: 22),
                nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
                nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                detailLabel.leadingAnchor.constraint(greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: 12),
                detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                detailLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func updateTrackingAreas() {
            if let hoverTracking { removeTrackingArea(hoverTracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area); hoverTracking = area
            super.updateTrackingAreas()
        }
        override func mouseEntered(with event: NSEvent) { isHovered = true }
        override func mouseExited(with event: NSEvent) { isHovered = false }
        override func draw(_ dirtyRect: NSRect) {
            guard isHighlighted || isHovered else { return }
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let theme = WorkspaceVisualThemePreferences.current
            let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
            if theme == .classic {
                if isHighlighted {
                    NSColor.labelColor.withAlphaComponent(dark ? 0.09 : 0.06).setFill()
                    pill.fill()
                }
            } else {
                theme.accentColor.withAlphaComponent(isHighlighted ? (dark ? 0.18 : 0.12) : (dark ? 0.09 : 0.06)).setFill()
                pill.fill()
                if isHighlighted {
                    theme.accentColor.withAlphaComponent(dark ? 0.36 : 0.28).setStroke()
                    pill.lineWidth = 1; pill.stroke()
                }
            }
        }
    }

    private let headerLabel = NSTextField(labelWithString: "常用与置顶主机")
    private let switcherButton = NSButton(title: "", target: nil, action: nil)
    private let rowsStack = NSStackView()
    var onOpenProfile: ((UUID) -> Void)?
    var onQuickSwitch: (() -> Void)?
    private(set) var hasEntries = false
    var displayedProfileIDs: [UUID] {
        rowsStack.arrangedSubviews.compactMap { ($0 as? LaunchRowButton)?.profileID }
    }

    private(set) var maxWidthConstraint: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        headerLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor

        switcherButton.isBordered = false
        switcherButton.font = .systemFont(ofSize: 11, weight: .medium)
        switcherButton.contentTintColor = .controlAccentColor
        switcherButton.lineBreakMode = .byTruncatingTail
        switcherButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        switcherButton.target = self
        switcherButton.action = #selector(triggerQuickSwitch)
        switcherButton.setAccessibilityLabel("快速搜索会话")

        let header = NSStackView(views: [headerLabel, NSView(), switcherButton])
        header.orientation = .horizontal
        header.alignment = .centerY

        let divider = ThemedDividerView(); divider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 2

        let body = NSStackView(views: [header, divider, rowsStack])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 8
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)

        let preferredWidth = widthAnchor.constraint(equalToConstant: 440)
        preferredWidth.priority = .defaultHigh
        maxWidthConstraint = widthAnchor.constraint(lessThanOrEqualToConstant: 440)
        NSLayoutConstraint.activate([
            preferredWidth,
            maxWidthConstraint,
            body.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            header.widthAnchor.constraint(equalTo: body.widthAnchor),
            divider.widthAnchor.constraint(equalTo: body.widthAnchor),
            rowsStack.widthAnchor.constraint(equalTo: body.widthAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyVisualTheme() {
        let theme = WorkspaceVisualThemePreferences.current
        switcherButton.contentTintColor = theme.dynamicReadableAccent
        rowsStack.arrangedSubviews.forEach { view in
            if let row = view as? LaunchRowButton { row.iconView.refresh() }
            view.needsDisplay = true
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let theme = WorkspaceVisualThemePreferences.current
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        if theme == .classic {
            NSColor.labelColor.withAlphaComponent(dark ? 0.04 : 0.03).setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
            path.stroke()
        } else {
            (theme.cardSurface(dark: dark) ?? NSColor.labelColor.withAlphaComponent(0.05)).setFill()
            path.fill()
            theme.dividerColor(dark: dark).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    func update(configuration: Configuration, unlocked: Bool) {
        rowsStack.arrangedSubviews.forEach { rowsStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let hint = ShortcutRuntime.hint(.quickSwitch)
        switcherButton.title = "快速搜索会话" + (hint.isEmpty ? "" : "  " + hint)
        guard unlocked else {
            hasEntries = false; isHidden = true; return
        }
        let visible = SessionCatalogPresentation.visibleConfiguration(configuration).profiles
        guard !visible.isEmpty else {
            hasEntries = false; isHidden = true; return
        }
        let pins = (try? SessionPins.load().keys) ?? []
        let sorted = visible.sorted { a, b in
            let pinA = pins.contains(SessionPins.session(a.id))
            let pinB = pins.contains(SessionPins.session(b.id))
            if pinA != pinB { return pinA }
            if a.quickConnect != b.quickConnect { return a.quickConnect }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        for profile in sorted.prefix(4) {
            let row = LaunchRowButton(frame: .zero)
            row.profileID = profile.id
            row.iconView.style = .session(profile.kind, shortcut: false)
            row.nameLabel.stringValue = profile.name
            let group = SessionDirectory.normalize(profile.group)
            let endpoint = profile.kind == .local ? "本地终端" : (profile.username.isEmpty ? profile.host : "\(profile.username)@\(profile.host)")
            row.detailLabel.stringValue = endpoint + (group.isEmpty ? "" : " · " + String(group.split(separator: "/").last ?? ""))
            row.toolTip = profile.name + "\n" + row.detailLabel.stringValue
            row.setAccessibilityLabel("打开会话 " + profile.name)
            row.target = self
            row.action = #selector(openRow(_:))
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        hasEntries = true
    }

    @objc private func openRow(_ sender: LaunchRowButton) {
        if let id = sender.profileID { onOpenProfile?(id) }
    }
    @objc private func triggerQuickSwitch() {
        onQuickSwitch?()
    }
}
