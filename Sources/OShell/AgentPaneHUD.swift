// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import OShellCore

private final class PaneApprovalButton: NSButton {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let window, window.isKeyWindow, window.attachedSheet == nil, NSApp.modalWindow == nil,
              let pane = (window.windowController as? WorkspaceController)?.selectedTab?.activePane,
              isDescendant(of: pane.agentControlBar), AgentCoordinator.shared.current(pane.id)?.state == "pending_approval" else { return false }
        return super.performKeyEquivalent(with: event)
    }
}

final class AgentPaneHUD: NSObject {
    private weak var pane: TerminalPane?
    private let coordinator = AgentCoordinator.shared
    private let icon = NSImageView(), mode = NSPopUpButton(), actions = NSStackView(), approval = NSStackView()
    private let pause = NSButton(), prefix = NSButton()
    private var approveButton: NSButton?
    private let preview: NSScrollView, editor: NSTextView
    private var pending: UUID?
    init(pane: TerminalPane) {
        self.pane = pane
        (preview, editor) = textEditor("", editable: false)
        super.init()
        editor.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        editor.textContainerInset = NSSize(width: 3, height: 1)
        editor.setAccessibilityLabel("完整待批命令")
        preview.autohidesScrollers = true
        let bar = pane.agentControlBar, label = pane.agentControlLabel
        label.font = .systemFont(ofSize: 11, weight: .medium); label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultLow, for: .horizontal); label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        func button(_ title: String, _ action: Selector, _ id: String) -> NSButton {
            let b = PaneApprovalButton(title: title, target: self, action: action)
            b.identifier = .init("terminal.mcp." + id); b.controlSize = .small; b.bezelStyle = .rounded
            return b
        }
        mode.isBordered = false; mode.controlSize = .small; mode.target = self; mode.action = #selector(change)
        mode.setAccessibilityLabel("此终端的 MCP 权限")
        let sensitive = button("敏感输入…", #selector(secret), "sensitive")
        let remove = button("", #selector(revoke), "stop")
        remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "移出 MCP 授权"); remove.toolTip = "移出 MCP 授权"
        pause.target = self; pause.action = #selector(toggle); pause.controlSize = .small; pause.bezelStyle = .rounded
        let yes = button("批准 ⌘⏎", #selector(approve), "approve"), no = button("拒绝 ⌘⎋", #selector(deny), "deny")
        approveButton = yes
        yes.keyEquivalent = "\r"; no.keyEquivalent = "\u{1b}"
        yes.keyEquivalentModifierMask = .command; no.keyEquivalentModifierMask = .command
        let theme = WorkspaceVisualThemePreferences.current
        yes.contentTintColor = theme == .classic ? .controlAccentColor : theme.dynamicReadableAccent
        prefix.target = self; prefix.action = #selector(allowPrefix); prefix.controlSize = .small; prefix.bezelStyle = .rounded
        prefix.identifier = .init("terminal.mcp.allowPrefix")
        for view in [mode, sensitive, pause, remove] { actions.addArrangedSubview(view) }
        for view in [yes, prefix, no] { approval.addArrangedSubview(view) }
        let head = NSStackView(views: [icon, label, actions, approval])
        for row in [head, actions, approval] { row.spacing = 3; row.alignment = .centerY }
        for view in [head, preview] { view.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(view) }
        NSLayoutConstraint.activate([head.leadingAnchor.constraint(equalTo: bar.leadingAnchor), head.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            head.topAnchor.constraint(equalTo: bar.topAnchor), head.heightAnchor.constraint(equalToConstant: 28),
            icon.widthAnchor.constraint(equalToConstant: 14), preview.topAnchor.constraint(equalTo: head.bottomAnchor),
            preview.leadingAnchor.constraint(equalTo: bar.leadingAnchor), preview.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            preview.heightAnchor.constraint(equalToConstant: 33)])
    }
    func update(workspace: WorkspaceController) {
        guard let pane else { return }
        let id = pane.id, op = coordinator.current(id), state = coordinator.sessionState(pane, workspace: workspace)
        let isPending = state == "pending_approval"
        actions.isHidden = isPending; preview.isHidden = !isPending; approval.isHidden = !isPending
        let paused = coordinator.pauseReason(pane, in: workspace)
        pause.title = paused != nil ? "继续" : (state == "executing" ? "中断" : "暂停")
        let label: String, symbol: String
        switch state {
        case "paused": label = "已暂停：" + (paused ?? ""); symbol = "pause.circle.fill"
        case "preparing_shell": label = "正在准备 Shell…"; symbol = "gearshape.2"
        case "executing": label = "正在执行：" + String(op?.command.prefix(while: { !$0.isNewline }) ?? ""); symbol = "gearshape.2"
        case "pending_approval": label = "待批准命令（" + (coordinator.clientName(op?.client) ?? "客户端") + "）"; symbol = "exclamationmark.shield.fill"
        default: label = "MCP 待命" + (coordinator.clientName(workspace.agentAuthorization.clientID).map { " · " + $0 } ?? ""); symbol = "circle.fill"
        }
        let theme = WorkspaceVisualThemePreferences.current
        approveButton?.contentTintColor = theme == .classic ? .controlAccentColor : theme.dynamicReadableAccent
        pane.agentControlLabel.stringValue = label; pane.agentControlLabel.toolTip = label
        pane.agentControlLabel.textColor = paused != nil || isPending ? .systemOrange : .labelColor
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        icon.contentTintColor = (paused == nil && !isPending && theme != .classic) ? theme.dynamicReadableAccent : pane.agentControlLabel.textColor
        let rules = coordinator.grants[id]?.allowlist.count ?? 0
        mode.removeAllItems(); mode.addItems(withTitles: AgentPermission.allCases.map(\.title))
        if rules > 0 { mode.menu?.addItem(.separator()); mode.addItem(withTitle: "清除会话规则（\(rules)）") }
        mode.selectItem(withTitle: coordinator.permission(pane, in: workspace).title)
        mode.toolTip = "会话临时规则：\(rules)"
        if let op, isPending {
            let name = !pane.agentReadOnlyAutomation && op.permission != .ask ? AgentCommandPolicy.suggestedPrefix(op.command) : nil
            prefix.isHidden = name == nil; prefix.title = name.map { "本会话允许 \($0) *" } ?? ""
            if pending != op.id { editor.string = op.command; editor.scrollRangeToVisible(NSRange(location: 0, length: 0)) }
            pending = op.id
        } else { pending = nil; editor.string = "" }
    }
    @objc private func approve() { if let pending { coordinator.approve(pending, allow: true) } }
    @objc private func deny() { if let pending { coordinator.approve(pending, allow: false) } }
    @objc private func allowPrefix() { if let pending { coordinator.approve(pending, allow: true, allowPrefix: true) } }
    @objc private func change() {
        guard let pane else { return }
        if AgentPermission.allCases.indices.contains(mode.indexOfSelectedItem) { coordinator.setPermission(AgentPermission.allCases[mode.indexOfSelectedItem], pane: pane.id) }
        else { coordinator.grants[pane.id]?.allowlist.removeAll(); coordinator.notify() }
    }
    @objc private func toggle() {
        guard let pane, let ws = coordinator.authorized(pane) else { return }
        if coordinator.pauseReason(pane, in: ws) != nil {
            do { try coordinator.resume(pane) } catch { Dialogs.message(error.localizedDescription) }
        } else { coordinator.takeover(pane.id, reason: "用户暂停自动执行", interrupt: coordinator.current(pane.id)?.sent == true) }
    }
    @objc private func secret() { pane?.sensitiveInput() }
    @objc private func revoke() { if let pane { coordinator.revoke(pane.id) } }
}
