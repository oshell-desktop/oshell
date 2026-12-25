// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

/// Prefer labels when space permits; actions also remain in the app menus.
final class WorkspaceToolbar: NSStackView {
    static let compactThreshold: CGFloat = 1180
    private(set) var showsButtonLabels = true
    private var compactTitles = [ObjectIdentifier: String]()
    var compactButtons = [NSButton]() {
        didSet {
            for button in compactButtons where !button.title.isEmpty {
                compactTitles[ObjectIdentifier(button)] = button.title
            }
            applyCompactPresentation()
        }
    }
    func setCompactTitle(_ title: String, for button: NSButton) {
        compactTitles[ObjectIdentifier(button)] = title
        let visibleTitle = showsButtonLabels ? title : ""
        let position: NSControl.ImagePosition = showsButtonLabels ? .imageLeading : .imageOnly
        if button.title != visibleTitle { button.title = visibleTitle }
        if button.imagePosition != position { button.imagePosition = position }
    }
    func showButtonLabels(_ visible: Bool) {
        showsButtonLabels = visible
        applyCompactPresentation()
    }
    private func applyCompactPresentation() {
        let position: NSControl.ImagePosition = showsButtonLabels ? .imageLeading : .imageOnly
        for button in compactButtons {
            if !showsButtonLabels, !button.title.isEmpty {
                compactTitles[ObjectIdentifier(button)] = button.title
            }
            let targetTitle = showsButtonLabels ? (compactTitles[ObjectIdentifier(button)] ?? button.title) : ""
            if button.title != targetTitle { button.title = targetTitle }
            if button.imagePosition != position { button.imagePosition = position }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua

        if theme.toolbarStyle == .segmentedPills {
            var groups = [[NSView]]()
            var current = [NSView]()
            for view in arrangedSubviews where !view.isHidden {
                let isDivider = view is NSBox || view is ThemedDividerView || (type(of: view) == NSView.self && view.subviews.isEmpty)
                if isDivider {
                    if !current.isEmpty { groups.append(current); current = [] }
                } else {
                    current.append(view)
                }
            }
            if !current.isEmpty { groups.append(current) }

            let fill = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.045 : 0.035)
            let stroke = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.08 : 0.07)
            for group in groups {
                let union = group.reduce(NSRect.null) { $0.union($1.frame) }
                guard !union.isNull, union.width > 8, union.height > 8 else { continue }
                let pill = NSRect(x: union.minX - 4, y: (bounds.height - 30) / 2, width: union.width + 8, height: 30)
                let path = NSBezierPath(roundedRect: pill, xRadius: 8, yRadius: 8)
                fill.setFill(); path.fill()
                stroke.setStroke(); path.lineWidth = 0.75; path.stroke()
            }
        }

        // Subtle accent capsule behind active push-on/push-off toolbar toggles (e.g. Sidebar, MCP).
        for case let button as NSButton in arrangedSubviews where !button.isHidden && button.state == .on {
            let rect = NSRect(x: button.frame.minX, y: (bounds.height - 26) / 2, width: button.frame.width, height: 26)
            guard rect.width >= 20 else { continue }
            let pill = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            theme.accentColor.withAlphaComponent(dark ? 0.14 : 0.10).setFill()
            pill.fill()
            theme.accentColor.withAlphaComponent(dark ? 0.34 : 0.26).setStroke()
            pill.lineWidth = 1
            pill.stroke()
        }
    }
}

/// Small windows reclaim the toolbar row instead of scrolling its controls.
final class WorkspaceToolbarHost: NSScrollView {
    static let minimumWidth: CGFloat = 980
    static let minimumHeight: CGFloat = 500
    static let restoreMargin: CGFloat = 48
    private(set) var isMinimal = false
    var focusMode = false { didSet { refreshPresentation() } }
    lazy var heightConstraint = heightAnchor.constraint(equalToConstant: WorkspaceVisualThemePreferences.current.toolbarHeight)
    private var previousWidth: CGFloat?
    init(_ toolbar: WorkspaceToolbar) {
        super.init(frame: .zero)
        drawsBackground = false; hasHorizontalScroller = false; hasVerticalScroller = false
        horizontalScrollElasticity = .none; verticalScrollElasticity = .none
        toolbar.translatesAutoresizingMaskIntoConstraints = true
        toolbar.clipsToBounds = true
        documentView = toolbar
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func applyVisualTheme(_ theme: WorkspaceVisualTheme = WorkspaceVisualThemePreferences.current) {
        drawsBackground = false
        refreshPresentation()
        (documentView as? WorkspaceToolbar)?.needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        (documentView as? WorkspaceToolbar)?.needsDisplay = true
    }
    override func layout() {
        super.layout()
        refreshPresentation()
    }
    func refreshPresentation() {
        guard let toolbar = documentView as? WorkspaceToolbar else { return }
        let theme = WorkspaceVisualThemePreferences.current
        if theme != .classic {
            // Minimalist themes use ModernHeaderToolbarView: never collapse the header on narrow windows!
            isMinimal = false
            if !toolbar.isHidden { toolbar.isHidden = true }
            let targetHeight: CGFloat = focusMode ? 0 : ModernHeaderToolbarView.barHeight
            if heightConstraint.constant != targetHeight { heightConstraint.constant = targetHeight }
            return
        }
        let size = window?.contentView?.bounds.size ?? bounds.size
        guard size.width > 0 else { return }
        // Retry labels only after a width change, avoiding repeated label/icon
        // toggles during AppKit's layout passes at the same window size.
        if previousWidth != size.width {
            previousWidth = size.width
            toolbar.showButtonLabels(size.width >= WorkspaceToolbar.compactThreshold)
        }
        if toolbar.fittingSize.width > size.width { toolbar.showButtonLabels(false) }
        let neededWidth = max(Self.minimumWidth, toolbar.fittingSize.width)
        let margin = isMinimal ? Self.restoreMargin : 0
        isMinimal = size.width < neededWidth + margin || size.height < Self.minimumHeight + margin
        let collapsed = isMinimal || focusMode
        if toolbar.isHidden != collapsed { toolbar.isHidden = collapsed }
        let expandedHeight = theme.toolbarHeight
        let height: CGFloat = collapsed ? 0 : expandedHeight
        if heightConstraint.constant != height { heightConstraint.constant = height }
        let frame = NSRect(x: 0, y: 0, width: max(size.width, toolbar.fittingSize.width), height: expandedHeight)
        if toolbar.frame != frame { toolbar.frame = frame }
        if contentView.bounds.origin != .zero { contentView.scroll(to: .zero) }
    }
}

enum WorkspaceToolbarIcon: String, CaseIterable {
    case sidebar = "sidebar.left"
    case catalog = "server.rack"
    case quickConnect = "bolt.fill"
    case newSession = "plus.rectangle"
    case local = "terminal"
    case files = "folder"
    case session = "macwindow"
    case defaults = "gearshape.2"
    case split = "rectangle.split.2x1"
    case tabGroups = "rectangle.stack"
    case groupArrangement = "rectangle.3.group"
    case paneArrangement = "rectangle.split.2x2"
    case tools = "wrench.and.screwdriver"
    case search = "magnifyingglass"
    case record = "record.circle"
    case stopRecording = "stop.circle"
    case mcp = "puzzlepiece.extension"
    case proxy = "network"
    case update = "arrow.down.circle"
    case installUpdate = "arrow.down.circle.fill"
    case settings = "gearshape"

    // Rebuilding session/group menus reuses the same template images.
    private static let images: [Self: NSImage] = Dictionary(uniqueKeysWithValues: allCases.map { icon in
        let symbol = NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil)
            ?? NSImage(named: NSImage.actionTemplateName)!
        var image = symbol.withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) ?? symbol
        if icon == .session {
            let window = image
            let gear = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: nil)!
            image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
                window.draw(in: NSRect(x: 0, y: 3, width: 19, height: 15))
                NSGraphicsContext.current?.cgContext.clear(CGRect(x: 11, y: 0, width: 11, height: 11))
                gear.draw(in: NSRect(x: 12, y: 0, width: 10, height: 10)); return true
            }
        }
        image.isTemplate = true
        return (icon, image)
    })
    var image: NSImage { Self.images[self]! }
}

extension WorkspaceController {
    func configurePropertyButtons() {
        sessionPropertiesControl.editCurrent = { [weak self] in self?.editCurrentSessionProfile() }
        sessionPropertiesControl.updateMenu = { [weak self] menu in self?.populateSessionPropertiesMenu(menu) }
        sessionPropertiesControl.refreshMenu()
        splitButton.identifier = .init("toolbar.split"); splitButton.bezelStyle = .texturedRounded
        splitButton.setAccessibilityLabel("分屏"); splitButton.toolTip = "分屏：新建左右或上下终端分屏"
        splitButton.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let menu = NSMenu(); menu.autoenablesItems = false
        let heading = menu.addItem(withTitle: "", action: nil, keyEquivalent: ""); heading.image = WorkspaceToolbarIcon.split.image
        for (title, action, hint) in [
            ("左右分屏", #selector(splitVertical), "使用当前会话配置新建左右终端分屏"),
            ("上下分屏", #selector(splitHorizontal), "使用当前会话配置新建上下终端分屏"),
            ("放大当前分屏", #selector(togglePaneZoom), "临时放大当前分屏，再次操作恢复布局和比例"),
            ("下一个分屏", #selector(nextPane), "切换到当前标签中的下一个终端"),
            ("上一个分屏", #selector(previousPane), "切换到当前标签中的上一个终端")
        ] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = self; item.toolTip = hint
        }
        splitButton.menu = menu
    }
    var canEditCurrentSessionProfile: Bool {
        guard isSecurityUnlocked, let pane = selectedTab?.activePane else { return false }
        return !pane.isBlank && !pane.isShutdown && pane.profile.kind == .ssh
    }
    func setCompactButtonTitle(_ title: String, for button: NSButton) {
        if let topToolbar { topToolbar.setCompactTitle(title, for: button) }
        else if button.title != title { button.title = title }
    }
    func refreshUpdateButton() {
        let updater = appUpdater
        setCompactButtonTitle(updater.hasPendingInstallation ? "安装更新" : "更新", for: updateButton)
        updateButton.image = (updater.hasPendingInstallation ? WorkspaceToolbarIcon.installUpdate : .update).image
        updateButton.setAccessibilityLabel(updater.hasPendingInstallation ? "安装已下载的更新" : "检查更新")
        updateButton.isEnabled = isSecurityUnlocked && updater.canCheck
        updateButton.toolTip = updater.hasPendingInstallation ? "更新已下载，点击确认安装并重启 OShell" : (updater.canCheck ? "检查更新：发现新版本后弹出升级确认窗口" : "正在检查或处理更新，请稍候")
        topToolbar?.needsLayout = true
        topToolbar?.enclosingScrollView?.needsLayout = true
        modernHeaderBar?.refresh()
    }
    func refreshToolbarActions() {
        refreshGlobalProxyButton()
        refreshUpdateButton()
        sessionPropertiesControl.isEnabled = isSecurityUnlocked
        sessionPropertiesControl.setEnabled(canEditCurrentSessionProfile, forSegment: 0)
        sessionPropertiesControl.setEnabled(isSecurityUnlocked, forSegment: 1)
        sessionPropertiesControl.setToolTip(canEditCurrentSessionProfile ? "编辑当前会话属性：" + (selectedTab?.activePane.profile.name ?? "") : "请先选择 SSH 会话；箭头菜单仍可编辑默认或其他会话", forSegment: 0)
        splitButton.isEnabled = isSecurityUnlocked && selectedTab?.activePane.isShutdown == false
        for item in splitButton.menu?.items.dropFirst() ?? [] {
            item.isEnabled = splitButton.isEnabled && validateMenuItem(item)
            if item.action == #selector(togglePaneZoom) { item.toolTip = "临时放大 / 恢复原布局 · " + ShortcutRuntime.hint(.zoomPane) }
        }
        modernHeaderBar?.refresh()
    }
    @objc func editCurrentSessionProfile() {
        guard canEditCurrentSessionProfile, let pane = selectedTab?.activePane else { return }
        if pane.sshConnectionGroup?.isExternal == true {
            showCurrentSessionProperties()
            return
        }
        if configuration.profiles.contains(where: { $0.id == pane.profile.id }) {
            editSavedSession(profileID: pane.profile.id)
            return
        }
        PopupPresentation.performTopLevelModal(over: window) {
            let source = pane.profile
            var sshMode: SSHSessionMode?
            var targetChange: TargetPasswordChange?
            var titleChoice: (UUID, SessionTitleDisplayMode)?
            guard let profile = Dialogs.session(source, profiles: credentialProfiles, directories: SessionDirectory.all(configuration), defaults: configuration.sessionDefaults, proxies: configuration.proxies, manageProxies: manageProxiesForEditor, localSelection: { sshMode = $0; targetChange = $1 }, titleSelection: { titleChoice = ($0, $1) }) else { return }
            var value = configuration
            guard !value.profiles.contains(where: { $0.id == source.id }) else { Dialogs.message("会话已在其他窗口保存，请重新打开属性。"); return }
            value.profiles.append(profile)
            if saveConfiguration(value, targetEdit: targetChange.map { .init(id: profile.id, expectedRevision: nil, change: $0) }, modeUpdates: sshMode.map { [profile.id: $0] } ?? [:]) { saveSessionTitleChoice(titleChoice) }
        }
    }
}
