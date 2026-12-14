// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import OShellCore

private final class AgentPanelStack: NSStackView { override var isFlipped: Bool { true } }

final class AgentControlView: InterfaceSurfaceView {
    private weak var workspace: WorkspaceController?
    private let coordinator = AgentCoordinator.shared
    private let stack = AgentPanelStack(), scroll = NSScrollView()
    private let status = AppUI.label("", size: 11, secondary: true)
    private let serviceState = AppUI.label("", size: 12, weight: .medium)
    private let serviceSwitch = NSSwitch()
    private let clients = NSPopUpButton(), scope = NSPopUpButton(frame: .zero, pullsDown: true), allowed = NSPopUpButton(), permissions = NSPopUpButton()
    private let permissionHint = AppUI.label("", size: 11, secondary: true)
    private let connectionHint = AppUI.label("", size: 11, secondary: true)
    private let retentionHint = AppUI.label("", size: 10, secondary: true)
    private var retentionObserver: NSObjectProtocol?
    private var themeObserver: NSObjectProtocol?
    private let headerIcon = NSImageView(image: NSImage(systemSymbolName: "network", accessibilityDescription: nil)!)
    private let sessionHint = AppUI.label("", size: 11, secondary: true)
    private let activityTitle = AppUI.label("", size: 13, weight: .semibold)
    private let records = NSStackView()
    private var pairButton: ActionButton!, grantButton: ActionButton!, unpairButton: ActionButton!, resetButton: ActionButton!, restoreButton: ActionButton!
    private var detached: AIAssistantWindow?, observer: NSObjectProtocol?
    private var archiveWindow: AgentArchiveWindow?
    private var layingOut = false
    var isDetachedVisible: Bool { detached?.window?.isVisible == true }
    init(workspace: WorkspaceController) {
        self.workspace = workspace; super.init(frame: NSRect(x: 0, y: 0, width: 440, height: 700))

        identifier = .init("agent.control")
        let title = AppUI.label("MCP 控制中心", size: 22, weight: .semibold)
        let subtitle = AppUI.label("连接本机 Agent · 授权、执行与审计", size: 11, secondary: true)
        let heading = NSStackView(views: [title, subtitle]); heading.orientation = .vertical; heading.alignment = .leading; heading.spacing = 4
        headerIcon.symbolConfiguration = .init(pointSize: 26, weight: .medium)
        headerIcon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        let header = AppUI.row([headerIcon, heading, NSView()]); header.spacing = 12
        header.translatesAutoresizingMaskIntoConstraints = false; addSubview(header)

        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 16, right: 16)
        scroll.drawsBackground = false; scroll.borderType = .noBorder; scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay; scroll.documentView = stack
        scroll.translatesAutoresizingMaskIntoConstraints = false; addSubview(scroll)
        // The document's height follows its content, never the window height.
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true

        let service = AppCard()
        serviceSwitch.target = self; serviceSwitch.action = #selector(serviceChanged)
        serviceSwitch.identifier = .init("mcp.service"); serviceSwitch.setAccessibilityLabel("本机 MCP 服务")
        service.add(AppUI.heading("本机 MCP 服务", trailing: serviceSwitch))
        service.add(serviceState)
        service.add(status); addCard(service)
        clients.identifier = .init("mcp.clients"); clients.target = self; clients.action = #selector(choiceChanged)
        service.add(clients)
        pairButton = AppUI.button("添加客户端…", symbol: "plus") { [weak self] in self?.pair() }; pairButton.identifier = .init("mcp.pair")
        resetButton = AppUI.button("重置凭据…") { [weak self] in self?.reset() }
        unpairButton = AppUI.button("移除") { [weak self] in self?.unpair() }
        service.add(AppUI.row([pairButton, resetButton, unpairButton]))
        service.add(connectionHint)
        let recovery = AppUI.button("连接恢复指引", symbol: "questionmark.circle") { [weak self] in self?.showRecovery() }
        recovery.identifier = .init("mcp.recovery"); service.add(recovery)

        let authorization = AppCard(); authorization.add(AppUI.heading("本窗口会话授权"))
        scope.identifier = .init("mcp.scope"); scope.setAccessibilityLabel("授权范围")
        authorization.add(field("范围", scope))
        permissions.addItems(withTitles: AgentPermission.allCases.map(\.title))
        permissions.target = self; permissions.action = #selector(choiceChanged)
        authorization.add(field("权限", permissions)); authorization.add(permissionHint)
        allowed.target = self; allowed.action = #selector(choiceChanged)
        authorization.add(field("客户端", allowed))
        grantButton = AppUI.button("开启授权", symbol: "checkmark.shield", primary: true) { [weak self] in self?.toggleAuthorization() }
        grantButton.identifier = .init("mcp.authorize")
        authorization.add(sessionHint); authorization.add(grantButton)
        restoreButton = AppUI.button("恢复全部排除项") { [weak self] in
            self?.workspace?.agentAuthorization.excludedPaneIDs.removeAll(); self?.coordinator.notify()
        }
        authorization.add(restoreButton); addCard(authorization)
        addBody(activityTitle)
        records.orientation = .vertical; records.alignment = .leading; records.spacing = 8; addBody(records)

        let archives = AppUI.button("审计与回放", symbol: "clock.arrow.circlepath") { [weak self] in self?.openArchives() }
        archives.identifier = .init("mcp.archives")
        let detached = AppUI.button("独立窗口", symbol: "macwindow") { [weak self] in self?.detach() }
        detached.identifier = .init("mcp.detach")
        let footer = NSStackView(); footer.orientation = .vertical; footer.alignment = .leading; footer.spacing = 6
        AppUI.add(AppUI.row([archives, NSView(), detached]), to: footer)
        let retention = AppUI.button("审计保留设置…", symbol: "clock.badge.gearshape") { AgentAuditMaintenance.shared.showSettings() }
        retention.identifier = .init("mcp.retention")
        AppUI.add(retention, to: footer); AppUI.add(retentionHint, to: footer)
        retentionObserver = NotificationCenter.default.addObserver(forName: AgentAuditMaintenance.changed, object: nil, queue: .main) { [weak self] _ in self?.updateRetention() }
        updateRetention()
        footer.translatesAutoresizingMaskIntoConstraints = false; addSubview(footer)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20), header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20), header.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor), scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16), scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), footer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16), footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])
        observer = NotificationCenter.default.addObserver(forName: AgentCoordinator.changed, object: nil, queue: .main) { [weak self] _ in self?.render() }
        themeObserver = NotificationCenter.default.addObserver(forName: WorkspaceVisualThemePreferences.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.applyVisualTheme()
        }
        applyVisualTheme()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let retentionObserver { NotificationCenter.default.removeObserver(retentionObserver) }
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
    }
    private func applyVisualTheme() {
        let theme = WorkspaceVisualThemePreferences.current
        surfaceColor = theme.dynamicSidebarSurface
        headerIcon.contentTintColor = theme == .classic ? .controlAccentColor : theme.dynamicReadableAccent
        render()
    }
    private func updateRetention() {
        let retention = AgentAuditMaintenance.shared
        retentionHint.stringValue = "终端操作加密存档 · " + retention.summary + (retention.policy.enabled ? "\n" + retention.result : "")
        needsLayout = true
    }
    private func showRecovery(client: UUID? = nil) {
        let alert = PopupAlert(); alert.messageText = "MCP 连接恢复指引"
        alert.informativeText = coordinator.connectionStatus(client ?? clients.selectedItem?.representedObject as? UUID) + "\n\n" + AgentRecoveryGuidance.instructions
        alert.addButton(withTitle: "知道了"); alert.runModal()
    }
    private func addBody(_ view: NSView) {
        stack.addArrangedSubview(view); view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
    }
    private func addCard(_ card: AppCard) { addBody(card) }
    private func field(_ title: String, _ control: NSView) -> NSView {
        let label = AppUI.label(title, secondary: true); label.widthAnchor.constraint(equalToConstant: 44).isActive = true
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = AppUI.row([label, control])
        control.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -52).isActive = true
        return row
    }
    override func layout() {
        super.layout(); guard !layingOut else { return }; layingOut = true; defer { layingOut = false }
        stack.layoutSubtreeIfNeeded()
        let size = NSSize(width: scroll.contentSize.width, height: stack.fittingSize.height)
        if stack.frame.size != size { stack.setFrameSize(size) }
    }
    @objc private func serviceChanged() { toggleService() }
    @objc private func choiceChanged() {
        if let ws = workspace, !ws.agentAuthorization.active {
            ws.agentAuthorization.defaultPermission = AgentPermission.allCases[max(0, permissions.indexOfSelectedItem)]
            ws.agentAuthorization.clientID = allowed.selectedItem?.representedObject as? UUID
        }
        render()
    }
    private func attempt(_ action: () throws -> Void) { do { try action() } catch { Dialogs.message(error.localizedDescription) } }
    private func toggleService() { attempt { if coordinator.enabled { coordinator.disable() } else { try coordinator.enable() } }; render() }
    private func pair() {
        let alert = PopupAlert(); alert.messageText = "添加 MCP 客户端"; alert.informativeText = "为本机 Agent 创建配对凭据。名称仅用于辨认；配对后仍需单独授权终端。"
        let field = NSTextField(string: "Codex"); field.frame = NSRect(x: 0, y: 0, width: 320, height: 24); alert.accessoryView = field
        alert.addButton(withTitle: "创建配对"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        attempt {
            let token = try coordinator.pair(name: field.stringValue)
            try showConfiguration(token)
        }
    }
    private func showConfiguration(_ token: String) throws {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/OShell-MCP").path
        let alert = PopupAlert(); alert.messageText = "连接 OShell MCP"
        alert.informativeText = "选择客户端并复制配置。凭据仅显示这一次。"
        alert.accessoryView = try AgentConnectionConfigurationView(helper: helper, socket: coordinator.socketPath, token: token)
        alert.addButton(withTitle: "完成"); alert.runModal()
    }
    private func reset() {
        guard let id = clients.selectedItem?.representedObject as? UUID,
              Dialogs.confirm("重置配对凭据？", text: "旧凭据将立即失效，需要更新该客户端的配置。", action: "重置") else { return }
        attempt { try showConfiguration(coordinator.resetCredential(id)) }
    }
    private func unpair() {
        guard let id = clients.selectedItem?.representedObject as? UUID else { return }
        let alert = PopupAlert(); alert.messageText = "移除此客户端配对？"
        alert.informativeText = "该客户端的会话授权会一并撤销，已有存档保留。再次接入需要重新配对。"
        alert.addButton(withTitle: "移除配对"); alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { attempt { try coordinator.unpair(id) } }
    }
    @objc private func selectScope(_ sender: NSMenuItem) {
        guard let ws = workspace, !ws.agentAuthorization.active, let value = QuickSendScope(rawValue: sender.tag) else { return }
        if value == .selected {
            guard let selection = InputDialogs.targets(ws.inputPanes, selected: ws.agentAuthorization.selectedPaneIDs, title: "MCP 授权终端", forAgent: true) else { return }
            ws.agentAuthorization.selectedPaneIDs = selection
        } else if value == .selectedGroups {
            guard let groups = InputDialogs.groups(ws.quickSendGroups, selected: ws.agentAuthorization.selectedGroupIDs, forAgent: true) else { return }
            ws.agentAuthorization.selectedGroupIDs = groups
        }
        ws.agentAuthorization.scope = value; render()
    }
    private func toggleAuthorization() {
        guard let ws = workspace else { return }
        if ws.agentAuthorization.active {
            ws.agentAuthorization.active = false; ws.agentAuthorization.extraGrantedPaneIDs.removeAll()
            ws.agentAuthorization.excludedPaneIDs.removeAll(); ws.agentAuthorization.permissionOverrides.removeAll(); ws.agentAuthorization.pauses.removeAll()
        } else { ws.agentAuthorization.activate(in: ws) }
        coordinator.refreshConnections(); coordinator.notify()
    }
    func quickAuthorize(_ pane: TerminalPane) {
        guard let ws = workspace, pane.agentEligible else { return }
        if coordinator.authorized(pane) != nil { show(); ws.locateAgentPane(pane); return }
        attempt {
            try coordinator.enable()
            guard !coordinator.clients.isEmpty else { show(); return }
            if !ws.agentAuthorization.active {
                let selectedClient = ws.agentAuthorization.clientID
                let selectedPermission = ws.agentAuthorization.defaultPermission
                ws.agentAuthorization = .init(active: false, scope: .selected, clientID: selectedClient, defaultPermission: selectedPermission, selectedPaneIDs: [pane.id])
                ws.agentAuthorization.activate(in: ws)
            } else {
                ws.agentAuthorization.extraGrantedPaneIDs.insert(pane.id)
                ws.agentAuthorization.excludedPaneIDs.remove(pane.id)
            }
            coordinator.refreshConnections(); coordinator.notify()
        }
    }
    private func render() {
        guard let ws = workspace else { return }
        let authorization = ws.agentAuthorization, on = coordinator.enabled
        let panes = authorization.panes(in: ws, preview: true)
        let theme = WorkspaceVisualThemePreferences.current
        serviceSwitch.state = on ? .on : .off
        serviceState.stringValue = on ? "● 已开启 · 仅本机可接入" : "○ 未开启"
        serviceState.textColor = (on && theme != .classic) ? theme.dynamicReadableAccent : .labelColor
        status.stringValue = coordinator.message; status.isHidden = coordinator.message.hasPrefix("服务已")
        let selected = clients.selectedItem?.representedObject as? UUID
        clients.removeAllItems(); allowed.removeAllItems(); allowed.addItem(withTitle: "所有已配对客户端")
        for client in coordinator.clients {
            for choice in [clients, allowed] {
                choice.addItem(withTitle: client.name + " · " + client.id.uuidString.prefix(8)); choice.lastItem?.representedObject = client.id
            }
            if selected == client.id { clients.select(clients.lastItem) }
            if authorization.clientID == client.id { allowed.select(allowed.lastItem) }
        }
        if clients.numberOfItems == 0 { clients.addItem(withTitle: "暂无配对客户端") }
        let paired = !coordinator.clients.isEmpty
        pairButton.isEnabled = coordinator.clients.count < 32
        unpairButton.isEnabled = on && paired; resetButton.isEnabled = on && paired
        connectionHint.stringValue = coordinator.connectionStatus(clients.selectedItem?.representedObject as? UUID)
        permissions.selectItem(withTitle: authorization.defaultPermission.title)
        permissions.isEnabled = !authorization.active; allowed.isEnabled = !authorization.active; scope.isEnabled = !authorization.active
        let descriptions: [AgentPermission: String] = [.ask: "每条命令逐条批准。", .assist: "只读查询自动执行，其他命令需批准。",
            .full: "本地常规开发命令自动执行。SSH 仅自动执行只读查询，脚本与写入逐条审批。"]
        permissionHint.stringValue = descriptions[authorization.defaultPermission] ?? ""
        let menu = NSMenu(); menu.autoenablesItems = false
        var title = authorization.scope.title.replacingOccurrences(of: "（本窗口）", with: "").replacingOccurrences(of: "…", with: "")
        if authorization.scope == .currentGroup {
            let group = authorization.active ? authorization.selectedGroupIDs.first : ws.currentQuickSendGroupID
            title += " · " + (ws.quickSendGroups.first { $0.id == group }?.title ?? "无")
        } else if authorization.scope == .selected { title = "已选会话" }
        menu.addItem(withTitle: title + " · " + String(panes.count), action: nil, keyEquivalent: "")
        for choice in QuickSendScope.allCases {
            let item = menu.addItem(withTitle: choice.title, action: #selector(selectScope(_:)), keyEquivalent: "")
            item.target = self; item.tag = choice.rawValue; item.state = choice == authorization.scope ? .on : .off
        }
        scope.menu = menu
        sessionHint.stringValue = authorization.active ? "● 已对所选范围开启授权" : "授权后首次执行时准备 Shell。"
        sessionHint.textColor = (authorization.active && theme != .classic) ? theme.dynamicReadableAccent : .secondaryLabelColor
        grantButton.title = authorization.active ? "关闭本窗口授权" : "开启授权"
        grantButton.isEnabled = authorization.active || on && paired && (!panes.isEmpty || authorization.scope == .all ||
            authorization.scope == .selectedGroups && !authorization.selectedGroupIDs.isEmpty)
        restoreButton.isHidden = authorization.excludedPaneIDs.isEmpty
        let active = authorization.panes(in: ws)
        activityTitle.stringValue = "受控终端 · " + String(active.count)
        records.arrangedSubviews.forEach { records.removeArrangedSubview($0); $0.removeFromSuperview() }
        for pane in active.sorted(by: { (coordinator.current($0.id)?.state == "pending_approval" ? 0 : 1) < (coordinator.current($1.id)?.state == "pending_approval" ? 0 : 1) }) {
            let card = AppCard()
            card.add(AppUI.heading(pane.title, trailing: AppUI.button("定位") { [weak ws, weak pane] in if let pane { ws?.locateAgentPane(pane) } }))
            let group = ws.quickSendGroups.first { $0.panes.contains { $0 === pane } }?.title ?? ""
            card.add(AppUI.label(group + " · " + pane.agentControlLabel.stringValue, size: 11, secondary: true))
            let mode = NSPopUpButton(); mode.addItems(withTitles: AgentPermission.allCases.map(\.title))
            mode.selectItem(withTitle: coordinator.permission(pane, in: ws).title)
            mode.identifier = .init(pane.id.uuidString); mode.target = self; mode.action = #selector(changePermission(_:))
            card.add(field("权限", mode))
            if let op = coordinator.current(pane.id), op.state == "pending_approval" {
                card.add(AppUI.code(op.command, height: 60))
                card.add(AppUI.row([AppUI.button("批准", primary: true) { [weak self] in self?.coordinator.approve(op.id, allow: true) },
                    AppUI.button("拒绝") { [weak self] in self?.coordinator.approve(op.id, allow: false) }]))
            }
            let paused = coordinator.pauseReason(pane, in: ws) != nil
            card.add(AppUI.row([AppUI.button(paused ? "继续" : "暂停") { [weak self, weak pane] in
                guard let self, let pane else { return }
                if paused { self.attempt { try self.coordinator.resume(pane) } }
                else { self.coordinator.takeover(pane.id, reason: "用户暂停自动执行", interrupt: false) }
            }, AppUI.button("移出") { [weak self, weak pane] in if let pane { self?.coordinator.revoke(pane.id) } }]))
            AppUI.add(card, to: records)
        }
        for pane in ws.inputPanes where pane.agentAudit != nil && !active.contains(where: { $0 === pane }) {
            let card = AppCard(); card.add(AppUI.heading(pane.title))
            card.add(AppUI.label("继续加密存档", secondary: true))
            card.add(AppUI.row([AppUI.button("敏感输入…") { [weak pane] in pane?.sensitiveInput() },
                AppUI.button("结束存档") { [weak self, weak pane] in if let pane { self?.coordinator.endRecording(pane) } }]))
            AppUI.add(card, to: records)
        }
        needsLayout = true
    }
    @objc private func changePermission(_ sender: NSPopUpButton) {
        if let text = sender.identifier?.rawValue, let id = UUID(uuidString: text) { coordinator.setPermission(AgentPermission.allCases[sender.indexOfSelectedItem], pane: id) }
    }
    private func openArchives() {
        if archiveWindow == nil {
            let controller = AgentArchiveWindow()
            controller.onClose = { [weak self] in self?.archiveWindow = nil }
            archiveWindow = controller
        }
        archiveWindow?.showWindow(nil); archiveWindow?.window?.makeKeyAndOrderFront(nil)
    }
    func bind(_ pane: TerminalPane?) {
        render()
    }
    func show() {
        guard let workspace else { return }
        if (workspace.aiHost?.bounds.width ?? 0) < 820 || (workspace.aiHost?.bounds.height ?? 0) < 600 { detach() }
        else { detached?.close(); detached = nil; removeFromSuperview(); if let host = workspace.aiHost { frame = host.assistant.bounds; autoresizingMask = [.width, .height]; host.assistant.addSubview(self); host.showing = true; host.layoutSubtreeIfNeeded() } }
        workspace.aiButton.state = .on; workspace.refreshAgentIndicators(); bind(workspace.selectedTab?.activePane); render()
    }
    func hide() { detached?.close(); workspace?.aiHost?.showing = false; workspace?.aiButton.state = .off; workspace?.refreshAgentIndicators() }
    func detach() {
        guard let workspace else { return }; if let detached { detached.window?.makeKeyAndOrderFront(nil); return }
        removeFromSuperview(); workspace.aiHost?.showing = false; let controller = AIAssistantWindow(view: self); detached = controller
        controller.onClose = { [weak self] in self?.workspace?.aiButton.state = .off }; controller.window?.center(); controller.window?.makeKeyAndOrderFront(nil)
    }
    func shutdown() { archiveWindow?.close(); archiveWindow = nil; detached?.close(); detached = nil; removeFromSuperview() }
}
