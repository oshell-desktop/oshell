// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit
import OShellCore

enum SessionSidebarPreferences {
    static let visibleKey = "OShell.sessionSidebar.visible"
    static let widthKey = "OShell.sessionSidebar.width"
    private static let shortcutKey = "OShell.sessionSidebar.shortcut"
    static var visible: Bool { UserDefaults.standard.bool(forKey: visibleKey) }
    static var width: CGFloat {
        let saved = UserDefaults.standard.double(forKey: widthKey)
        return saved > 0 ? min(380, max(200, round(CGFloat(saved)))) : 250
    }
    static func saveWidth(_ value: CGFloat) {
        UserDefaults.standard.set(Double(min(380, max(200, round(value)))), forKey: widthKey)
    }
    static func saveShortcut(_ value: ShortcutOverride?) {
        if let value, let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: shortcutKey) }
        else { UserDefaults.standard.removeObject(forKey: shortcutKey) }
    }
    static func shortcuts(_ shared: KeyboardShortcuts) -> KeyboardShortcuts {
        var result = shared
        result.overrides.removeValue(forKey: ShortcutAction.sessionSidebar.rawValue)
        if let data = UserDefaults.standard.data(forKey: shortcutKey), let value = try? JSONDecoder().decode(ShortcutOverride.self, from: data) {
            // A shared binding arriving from another device takes precedence.
            if let key = value.shortcut, result.conflict(key, excluding: .sessionSidebar) != nil {
                result.overrides[ShortcutAction.sessionSidebar.rawValue] = .init(nil)
            } else { result.overrides[ShortcutAction.sessionSidebar.rawValue] = value }
        }
        return result
    }
}

private final class SidebarRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let rect = bounds.insetBy(dx: 4, dy: 1.5)
        guard rect.width > 4, rect.height > 4 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let accent = NSColor.controlAccentColor
        let fillAlpha: CGFloat = isEmphasized ? (dark ? 0.28 : 0.16) : (dark ? 0.16 : 0.10)
        let strokeAlpha: CGFloat = isEmphasized ? (dark ? 0.42 : 0.28) : (dark ? 0.22 : 0.16)
        accent.withAlphaComponent(fillAlpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        accent.withAlphaComponent(strokeAlpha).setStroke()
        let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5)
        border.lineWidth = 1
        border.stroke()
    }
    // Keep normal readable text colors over the translucent rounded highlight.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

private final class SidebarCellView: NSTableCellView {
    let detailLabel = NSTextField(labelWithString: "")
    private var detailTrailing: NSLayoutConstraint!
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let label = NSTextField(labelWithString: "")
        let icon = SessionListIconView()
        label.lineBreakMode = .byTruncatingTail
        label.font = .systemFont(ofSize: 12.5)
        label.setContentCompressionResistancePriority(.defaultLow + 10, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.alignment = .right
        detailLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        detailLabel.textColor = .tertiaryLabelColor
        detailLabel.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)
        icon.imageScaling = .scaleProportionallyDown
        textField = label
        imageView = icon
        for view in [icon, label, detailLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        detailTrailing = detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailLabel.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 6),
            detailLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailTrailing
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private final class SidebarResizeHandle: NSView {
    weak var sidebarContainer: NSView?
    var onDrag: ((CGFloat) -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? {
        sidebarContainer?.isHidden == true ? nil : super.hitTest(point)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard sidebarContainer?.isHidden != true else { return }
        NSColor.separatorColor.setFill()
        NSRect(x: 1, y: 0, width: 1, height: bounds.height).fill()
    }
    override func resetCursorRects() {
        guard sidebarContainer?.isHidden != true else { return }
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }
    override func mouseDown(with event: NSEvent) {
        guard sidebarContainer?.isHidden != true, let window else { return }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            onDrag?(next.locationInWindow.x)
        }
    }
}

final class SessionSidebar: InterfaceSurfaceView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate {
    final class Node: NSObject {
        let key: String, title: String, subtitle: String, metadata: String, directory: String?
        let profileID: UUID?, linkID: UUID?
        let isLink: Bool
        let kind: SessionKind?
        var children = [Node](), visible = [Node]()
        init(key: String, title: String, subtitle: String = "", metadata: String, directory: String? = nil, profileID: UUID? = nil, isLink: Bool = false, linkID: UUID? = nil, kind: SessionKind? = nil) {
            self.key = key; self.title = title; self.subtitle = subtitle; self.metadata = metadata; self.directory = directory; self.profileID = profileID; self.isLink = isLink; self.linkID = linkID; self.kind = kind
        }
    }
    private final class Outline: NSOutlineView {
        var onReturn: (() -> Void)?
        var makeContextMenu: ((Int) -> NSMenu?)?
        override func menu(for event: NSEvent) -> NSMenu? {
            makeContextMenu?(row(at: convert(event.locationInWindow, from: nil)))
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty { onReturn?() }
            else { super.keyDown(with: event) }
        }
    }
    private let selectionOnly: Bool
    private var actions: SessionManager?
    private let tree = Outline()
    var outline: NSOutlineView { tree }
    let search = NSSearchField()
    private let status = NSTextField(labelWithString: "")
    private let root = Node(key: "root", title: "", metadata: "")
    private var nodes = [String: Node](), expanded = Set<String>(), filtering = false
    var onOpen: ((UUID) -> Void)?, onHide: (() -> Void)?, onManage: (() -> Void)?
    var onSelection: ((UUID?) -> Void)?
    var selectedProfileID: UUID? { (tree.item(atRow: tree.selectedRow) as? Node)?.profileID }
    init(selectionOnly: Bool = false) {
        self.selectionOnly = selectionOnly
        super.init(frame: .zero)
        let heading = NSTextField(labelWithString: "会话")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        func iconActionButton(_ symbol: String, label: String, action: Selector, identifier: String) -> NSButton {
            let button = NSButton(title: "", target: self, action: action)
            button.bezelStyle = .recessed; button.setButtonType(.momentaryPushIn)
            (button.cell as? NSButtonCell)?.showsBorderOnlyWhileMouseInside = true
            button.imagePosition = .imageOnly; button.imageScaling = .scaleProportionallyDown
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.image?.size = NSSize(width: 13, height: 13)
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = label; button.setAccessibilityLabel(label); button.identifier = .init(identifier)
            NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 24), button.heightAnchor.constraint(equalToConstant: 24)])
            return button
        }
        let expand = iconActionButton("arrow.up.left.and.arrow.down.right", label: "展开所有目录；搜索时仅操作当前结果", action: #selector(expandAll), identifier: "sidebar.session.expandAll")
        let collapse = iconActionButton("arrow.down.right.and.arrow.up.left", label: "收缩所有目录；搜索时仅操作当前结果", action: #selector(collapseAll), identifier: "sidebar.session.collapseAll")
        let manage = iconActionButton("slider.horizontal.below.rectangle", label: "管理会话", action: #selector(manageSessions), identifier: "sidebar.session.manage")
        let hide = iconActionButton("sidebar.left", label: "隐藏会话列表", action: #selector(hideSidebar), identifier: "sidebar.session.hide")

        let header = NSStackView(views: [heading, NSView(), expand, collapse, manage, hide])
        header.spacing = 2

        search.placeholderString = "搜索会话、主机或目录"; search.delegate = self
        search.identifier = .init(selectionOnly ? "session.link.sourceSearch" : "sidebar.session.search")
        search.setAccessibilityLabel("搜索会话列表")

        let searchRow: NSView
        if selectionOnly {
            let row = NSStackView(views: [search, expand, collapse])
            row.spacing = 4
            searchRow = row
        } else {
            searchRow = search
        }

        let column = NSTableColumn(identifier: .init("session"))
        column.width = 234; column.resizingMask = .autoresizingMask
        tree.addTableColumn(column); tree.outlineTableColumn = column
        tree.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tree.headerView = nil; tree.rowHeight = 30; tree.intercellSpacing = NSSize(width: 0, height: 1)
        tree.allowsMultipleSelection = !selectionOnly
        tree.indentationPerLevel = 14; tree.dataSource = self; tree.delegate = self; tree.target = self; tree.doubleAction = #selector(activateClicked)
        tree.onReturn = { [weak self] in self?.activateSelected() }
        tree.makeContextMenu = { [weak self] row in self?.contextMenu(for: row) }
        tree.setAccessibilityLabel("会话目录树"); tree.identifier = .init(selectionOnly ? "session.link.sourceTree" : "sidebar.session.tree")
        tree.style = .plain
        tree.backgroundColor = .clear
        tree.usesAlternatingRowBackgroundColors = false

        let scroll = NSScrollView()
        scroll.documentView = tree; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)

        let footerDivider = NSBox(); footerDivider.boxType = .separator
        status.font = .systemFont(ofSize: 11); status.textColor = .secondaryLabelColor; status.lineBreakMode = .byTruncatingTail

        let components: [NSView] = (selectionOnly ? [] : [header]) + [searchRow, scroll, footerDivider, status]
        for view in components { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        if !selectionOnly {
            NSLayoutConstraint.activate([
                header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                header.heightAnchor.constraint(equalToConstant: 24)
            ])
        }
        NSLayoutConstraint.activate([
            searchRow.topAnchor.constraint(equalTo: selectionOnly ? topAnchor : header.bottomAnchor, constant: selectionOnly ? 8 : 6),
            searchRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            searchRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            searchRow.heightAnchor.constraint(equalToConstant: 26),
            scroll.topAnchor.constraint(equalTo: searchRow.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),
            footerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            // Keep the separator horizontal when the sidebar is first laid out at zero width.
            footerDivider.heightAnchor.constraint(equalToConstant: 1),
            footerDivider.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -6),
            status.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            status.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            status.heightAnchor.constraint(equalToConstant: 16)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func rememberExpanded() {
        guard !filtering else { return }
        expanded = Set(nodes.values.filter { $0.directory != nil && tree.isItemExpanded($0) }.map(\.key))
    }
    func reload(_ stored: Configuration) {
        let configuration = SessionCatalogPresentation.visibleConfiguration(stored)
        rememberExpanded(); let selected = (tree.item(atRow: tree.selectedRow) as? Node)?.key
        nodes.removeAll(); root.children = []
        var directories = ["": root]
        for path in SessionDirectory.all(configuration) {
            let node = Node(key: "d:" + path, title: String(path.split(separator: "/").last ?? ""), metadata: SessionSearchQuery.normalize(SessionDirectory.display(path)), directory: path)
            directories[path] = node; nodes[node.key] = node
        }
        for (path, node) in directories where !path.isEmpty { directories[SessionDirectory.parent(path)]?.children.append(node) }
        for profile in configuration.profiles {
            let detail = profile.kind == .local ? "本地" : profile.host
            let node = Node(key: "p:" + profile.id.uuidString, title: profile.name, subtitle: detail, metadata: SessionSearchQuery.metadata(profile), profileID: profile.id, kind: profile.kind)
            nodes[node.key] = node; directories[SessionDirectory.normalize(profile.group)]?.children.append(node)
        }
        let profiles = Dictionary(uniqueKeysWithValues: configuration.profiles.map { ($0.id, $0) })
        for link in selectionOnly ? [] : configuration.sessionLinks.entries {
            guard let profile = profiles[link.profileID] else { continue }
            let path = SessionLinks.directory(for: link.folder)
            let detail = profile.kind == .local ? "本地" : profile.host
            let node = Node(key: "l:" + link.id.uuidString, title: link.name, subtitle: detail, metadata: SessionSearchQuery.metadata(profile) + " " + SessionSearchQuery.normalize(link.name + " " + SessionDirectory.display(path)), profileID: profile.id, isLink: true, linkID: link.id, kind: profile.kind)
            nodes[node.key] = node; directories[path]?.children.append(node)
        }
        let pins = (try? SessionPins.load().keys) ?? []
        func pinned(_ node: Node) -> Bool { pins.contains(node.directory.map(SessionPins.directory) ?? node.profileID.map(SessionPins.session) ?? "") && !node.isLink }
        for node in [root] + Array(nodes.values) {
            node.children.sort {
                if node === root, pinned($0) != pinned($1) { return pinned($0) }
                if ($0.directory != nil) != ($1.directory != nil) { return $0.directory != nil }
                let result = $0.title.localizedStandardCompare($1.title)
                return result == .orderedSame ? $0.key < $1.key : result == .orderedAscending
            }
        }
        filter(preserving: selected)
    }
    func controlTextDidChange(_ notification: Notification) { rememberExpanded(); filter(preserving: nil) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selectionOnly && textView.hasMarkedText() { return false }
        if selector == #selector(NSResponder.moveDown(_:)) { if tree.numberOfRows > 0 { tree.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false); window?.makeFirstResponder(tree) }; return true }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if let row = (0..<tree.numberOfRows).first(where: { (tree.item(atRow: $0) as? Node)?.profileID != nil }) { tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false); activateSelected() }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) { search.stringValue = ""; controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); return true }
        return false
    }
    private func filter(preserving selected: String?) {
        let query = SessionSearchQuery(search.stringValue); filtering = !query.isEmpty
        var count = 0
        func visit(_ node: Node) -> Bool {
            node.visible = node.children.filter(visit)
            let matches = query.isEmpty || query.matches(normalized: node.metadata)
            if node.profileID != nil && matches { count += 1 }
            return matches || !node.visible.isEmpty
        }
        root.visible = root.children.filter(visit)
        tree.reloadData()
        tree.collapseItem(nil, collapseChildren: true)
        if filtering { tree.expandItem(nil, expandChildren: true) }
        else { for key in expanded.sorted(by: { $0.count < $1.count }) { if let node = nodes[key] { tree.expandItem(node) } } }
        if let selected, let node = nodes[selected], tree.row(forItem: node) >= 0 { tree.selectRowIndexes(IndexSet(integer: tree.row(forItem: node)), byExtendingSelection: false) }
        onSelection?(selectedProfileID)
        status.stringValue = query.isValid ? (count == 0 ? "没有匹配的会话" : (selectionOnly ? "\(count) 个会话" : "\(count) 个会话 / 快捷引用")) : "搜索内容过长，请缩短关键词"
    }
    func outlineViewSelectionDidChange(_ notification: Notification) { onSelection?(selectedProfileID) }
    @objc private func activateClicked() {
        guard tree.clickedRow >= 0 else { return }
        tree.selectRowIndexes(IndexSet(integer: tree.clickedRow), byExtendingSelection: false); activateSelected()
    }
    func activateSelected() {
        guard let node = tree.item(atRow: tree.selectedRow) as? Node else { return }
        if let id = node.profileID { onOpen?(id) }
        else if tree.isItemExpanded(node) { tree.collapseItem(node) } else { tree.expandItem(node) }
    }
    @objc private func expandAll() { tree.expandItem(nil, expandChildren: true); rememberExpanded() }
    @objc private func collapseAll() { tree.collapseItem(nil, collapseChildren: true); rememberExpanded() }
    @objc private func hideSidebar() { onHide?() }
    @objc private func manageSessions() { onManage?() }
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? Node ?? root).visible.count }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? Node ?? root).visible[index] }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.directory != nil }
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("sidebar.session.row")
        if let reused = outlineView.makeView(withIdentifier: id, owner: self) as? SidebarRowView { return reused }
        let row = SidebarRowView(); row.identifier = id; return row
    }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let id = NSUserInterfaceItemIdentifier("sidebar.session.cell")
        let cell: SidebarCellView
        if let reused = outlineView.makeView(withIdentifier: id, owner: self) as? SidebarCellView { cell = reused }
        else {
            cell = SidebarCellView()
            cell.identifier = id
        }
        cell.textField?.stringValue = node.title
        cell.textField?.font = .systemFont(ofSize: 12.5, weight: node.directory != nil ? .medium : .regular)
        if node.directory != nil {
            let childCount = node.visible.count
            cell.detailLabel.stringValue = childCount > 0 ? "\(childCount)" : ""
        } else {
            cell.detailLabel.stringValue = node.subtitle
        }
        let style: SessionListIcon = node.kind.map { .session($0, shortcut: node.isLink) } ?? (node.directory == SessionLinks.rootDirectory ? .linksDirectory : .directory)
        (cell.imageView as? SessionListIconView)?.style = style
        cell.toolTip = node.directory.map(SessionDirectory.display) ?? (style.label + "\n" + node.metadata)
        return cell
    }
    func configureActions(workspace: WorkspaceController) {
        actions = SessionManager(workspace: workspace, sidebar: self)
    }
    func contextMenu(for row: Int) -> NSMenu? {
        let node = row >= 0 ? tree.item(atRow: row) as? Node : nil
        if node != nil {
            if !tree.selectedRowIndexes.contains(row) { tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        }
        else { tree.deselectAll(nil) }
        let menu = actions?.sidebarContextMenu(tree.selectedRowIndexes.compactMap { tree.item(atRow: $0) as? Node }, clicked: node) ?? NSMenu()
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        for (title, action) in [("全部展开", #selector(expandAll)), ("全部收缩", #selector(collapseAll))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        return menu
    }
    func revealDirectory(_ directory: String) {
        search.stringValue = ""; filter(preserving: nil)
        var path = directory, ancestors = [String]()
        while !path.isEmpty { ancestors.append(path); path = SessionDirectory.parent(path) }
        for path in ancestors.reversed() { if let node = nodes["d:" + path] { tree.expandItem(node) } }
        if let node = nodes["d:" + directory], tree.row(forItem: node) >= 0 {
            let row = tree.row(forItem: node); tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false); tree.scrollRowToVisible(row)
        }
    }
    func dispose() { actions = nil; tree.makeContextMenu = nil; tree.delegate = nil; tree.dataSource = nil; tree.onReturn = nil; search.delegate = nil; onOpen = nil; onHide = nil; onManage = nil; onSelection = nil }
}

extension WorkspaceController {
    func wrapWithSessionSidebar(_ terminalWorkspace: NSView) -> NSView {
        let host = NSView(), divider = SidebarResizeHandle()
        let left = NSView(); sidebarContainer = left; divider.sidebarContainer = left
        sessionSidebar.translatesAutoresizingMaskIntoConstraints = false; left.addSubview(sessionSidebar)
        NSLayoutConstraint.activate([
            sessionSidebar.topAnchor.constraint(equalTo: left.topAnchor),
            sessionSidebar.bottomAnchor.constraint(equalTo: left.bottomAnchor),
            sessionSidebar.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            sessionSidebar.trailingAnchor.constraint(equalTo: left.trailingAnchor)
        ])
        for view in [left, terminalWorkspace, divider] { view.translatesAutoresizingMaskIntoConstraints = false; host.addSubview(view) }
        sidebarWidth = left.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: host.topAnchor),
            left.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            left.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            sidebarWidth!,
            divider.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: -1),
            divider.widthAnchor.constraint(equalToConstant: 5),
            divider.topAnchor.constraint(equalTo: host.topAnchor),
            divider.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            terminalWorkspace.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 1),
            terminalWorkspace.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            terminalWorkspace.topAnchor.constraint(equalTo: host.topAnchor),
            terminalWorkspace.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        divider.onDrag = { [weak self, weak host] windowX in
            guard let self, let host, self.sessionSidebarVisible else { return }
            let localX = host.convert(NSPoint(x: windowX, y: 0), from: nil).x
            let maxAllowed = min(380, max(200, host.bounds.width - 440))
            let clamped = min(maxAllowed, max(200, round(localX)))
            SessionSidebarPreferences.saveWidth(clamped)
            self.sidebarWidth?.constant = clamped
            host.layoutSubtreeIfNeeded()
        }
        sessionSidebar.configureActions(workspace: self)
        sessionSidebar.onOpen = { [weak self] id in
            guard let self, self.isSecurityUnlocked, let profile = self.configuration.profiles.first(where: { $0.id == id }) else { return }
            self.open(profile)
        }
        sessionSidebar.onHide = { [weak self] in self?.toggleSessionSidebar() }
        sessionSidebar.onManage = { [weak self] in self?.showSessionManager() }
        refreshSessionSidebar(); return host
    }
    func refreshSessionSidebar() {
        let show = sessionSidebarVisible && isSecurityUnlocked && !isFocusFullscreen
        sidebarContainer?.isHidden = !show
        sidebarWidth?.constant = show ? SessionSidebarPreferences.width : 0
        sessionSidebarButton.state = show ? .on : .off; sessionSidebarButton.isEnabled = isSecurityUnlocked && !isFocusFullscreen
        sessionSidebarButton.toolTip = "显示 / 隐藏会话列表 · " + ShortcutRuntime.hint(.sessionSidebar)
        if isSecurityUnlocked { sessionSidebar.reload(configuration) }
    }
    @objc func toggleSessionSidebar() {
        guard isSecurityUnlocked, !isFocusFullscreen else { return }
        setSessionSidebarVisible(!sessionSidebarVisible, focusSearch: true)
    }
    func setSessionSidebarVisible(_ visible: Bool, focusSearch: Bool = false) {
        let hadFocus = sessionSidebar.search.currentEditor() === window?.firstResponder || (window?.firstResponder as? NSView)?.isDescendant(of: sessionSidebar) == true
        sessionSidebarVisible = visible; UserDefaults.standard.set(visible, forKey: SessionSidebarPreferences.visibleKey)
        refreshSessionSidebar(); window?.contentView?.layoutSubtreeIfNeeded()
        if visible && focusSearch && !isFocusFullscreen { window?.makeFirstResponder(sessionSidebar.search) }
        else if !visible && hadFocus { selectedTab?.activePane.activate() }
    }
}
