// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import OShellCore

/// All hooks below exist only in the explicit test build and use disposable local shells and pairing keys.
final class AgentControlTest {
    private static var retained: AgentControlTest?
    private let workspace: WorkspaceController, root: URL, output: URL
    private let coordinator = AgentCoordinator.shared
    private var pane: TerminalPane!, other: TerminalPane!, token = "", timer: Timer?, child: Process?
    private var lastAction: String?, checks = [String: Bool]()
    private var previousAudits = [AgentAudit]()
    private init(_ workspace: WorkspaceController, root: URL, output: URL) { self.workspace = workspace; self.root = root; self.output = output }
    static func run(_ workspace: WorkspaceController) {
        guard let path = ProcessInfo.processInfo.environment["OSHELL_DATA_DIR"], let report = ProcessInfo.processInfo.environment["OSHELL_AGENT_OUTPUT"] else { return }
        let test = AgentControlTest(workspace, root: URL(fileURLWithPath: path), output: URL(fileURLWithPath: report)); retained = test
        do {
            try PrivateFile.write(Data("unsetopt GLOBAL_RCS\n".utf8), to: test.root.appendingPathComponent(".zshenv"))
            try PrivateFile.write(Data("unset HISTFILE\nPROMPT='oshell-agent-fixture%# '\nprecmd() { __fixture_prompt_status=$?; }\n".utf8), to: test.root.appendingPathComponent(".zshrc"))
            workspace.configuration.preferences.metal = false
            if let data = try? Data(contentsOf: test.root.appendingPathComponent("agent-ssh.json")), let fixture = try JSONSerialization.jsonObject(with: data) as? [String: Any], let port = fixture["port"] as? Int, let password = fixture["password"] as? String {
                let request = try ZOCLaunchRequest.parse(["/DEV:SSH", "/CONNECT:fixture:\(password)@127.0.0.1:\(port)", "/TITLE:本地终端", "/EMU:Xterm"])
                workspace.openExternal(request)
            } else { workspace.newLocal() }
            test.pane = workspace.selectedTab!.activePane
            workspace.newLocal(); test.other = workspace.selectedTab!.activePane
            let deadline = Date().addingTimeInterval(15)
            test.timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak test] timer in
                guard let test else { timer.invalidate(); return }
                if test.pane.agentEligible && test.other.agentEligible && test.pane.agentScreen().contains("oshell-agent-fixture") {
                    timer.invalidate(); test.begin()
                } else if Date() > deadline { timer.invalidate(); test.checks["shellReady"] = false; test.finish() }
            }
        } catch { test.checks["setup"] = false; test.finish() }
    }
    private func begin() {
        do {
            checks["serviceDefaultsOff"] = !coordinator.enabled
            let panel = workspace.getAIAssistant(); panel.detach()
            try coordinator.enable(); token = try coordinator.pair(name: "synthetic-client")
            let targetTab = workspace.tabs.first { $0.activePane === pane }!
            let menu = workspace.sessionTabContextMenu(targetTab.id)
            let item = menu.items.first { $0.identifier?.rawValue == "mcp.quick.authorize" }!
            for scope in QuickSendScope.allCases {
                var auth = WorkspaceAgentAuthorization(); auth.scope = scope
                auth.selectedPaneIDs = [pane.id]; auth.selectedGroupIDs = Set(workspace.quickSendGroups.map(\.id))
                auth.activate(in: workspace)
                let ids = Set(auth.panes(in: workspace).map(\.id))
                switch scope {
                case .current, .tab: checks["anchored-" + scope.title] = ids == [other.id]
                case .selected: checks["manualSelection"] = ids == [pane.id]
                case .visible: checks["visibleSelection"] = ids.contains(other.id) && !ids.contains(pane.id)
                case .all, .currentGroup, .selectedGroups: checks["container-" + scope.title] = ids == [other.id, pane.id]
                }
            }
            workspace.authorizeAgentFromTab(item)
            checks["quickAuthorizationTargetsClickedPane"] = coordinator.authorized(pane) === workspace && coordinator.authorized(other) == nil
            checks["noAuditOrHookOnGrant"] = coordinator.grants.isEmpty && pane.agentAudit == nil
            checks["idleHUD"] = !pane.agentControlBar.isHidden && pane.agentControlHeight.constant == 28
            checks["pairingRemembersService"] = UserDefaults.standard.bool(forKey: "OShell.mcp.serviceEnabled")
            let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/OShell-MCP").path
            try PrivateFile.write(Data(AgentClientConfiguration.codex(helper: helper, socket: coordinator.socketPath, token: token).utf8), to: root.appendingPathComponent("codex-mcp.toml"))
            try PrivateFile.write(Data(AgentClientConfiguration.opencode(helper: helper, socket: coordinator.socketPath, token: token).utf8), to: root.appendingPathComponent("opencode-mcp.json"))
            let object: [String: Any] = ["socket": coordinator.socketPath, "token": token, "pane": pane.id.uuidString, "ssh": pane.profile.kind == .ssh, "hidden": other.id.uuidString, "helper": Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/OShell-MCP").path]
            try PrivateFile.write(JSONSerialization.data(withJSONObject: object), to: root.appendingPathComponent("fixture.json"))
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [ProcessInfo.processInfo.environment["OSHELL_AGENT_RUNNER"] ?? "", "--fixture", root.path]
            let log = root.appendingPathComponent("protocol.log"); FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
            let file = try FileHandle(forWritingTo: log); process.standardOutput = file; process.standardError = file
            process.terminationHandler = { [weak self] process in DispatchQueue.main.async {
                guard let self else { return }; self.checks["stdioProtocol"] = process.terminationStatus == 0
                if let data = try? Data(contentsOf: self.root.appendingPathComponent("checks.json")), let values = try? JSONDecoder().decode([String: Bool].self, from: data) { self.checks.merge(values) { _, new in new } }
                self.finish()
            } }
            child = process; try process.run()
            timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in self?.action() }
        } catch { checks["begin"] = false; finish() }
    }
    private func action() {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("action.json")), let action = try? JSONSerialization.jsonObject(with: data) as? [String: String], let id = action["id"], lastAction != id else { return }
        lastAction = id
        do {
            func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
            switch action["action"] {
            case "approve", "deny", "allowPrefix":
                guard let op = coordinator.current(pane.id), op.id.uuidString == action["operation"], op.state == "pending_approval" else { throw ModelError.invalid("未找到待审批操作") }
                let buttons = views(pane.agentControlBar).compactMap { $0 as? NSButton }
                guard let button = buttons.first(where: { $0.identifier?.rawValue == "terminal.mcp." + action["action"]! && !$0.isHidden }) else { throw ModelError.invalid("缺少内联审批按钮") }
                checks["inlineFullPreview"] = views(pane.agentControlBar).compactMap { $0 as? NSTextView }.contains { $0.string == op.command } && pane.agentControlHeight.constant == 64
                checks["toolbarPendingCount"] = workspace.aiButton.title == "MCP · 待批 1"
                button.performClick(nil)
            case "permission": coordinator.setPermission(AgentPermission(rawValue: action["value"] ?? "") ?? .ask, pane: pane.id)
            case "waitForPrompt":
                guard pane.agentHasVisiblePrompt, coordinator.grants[pane.id]?.humanCommandPending == false else {
                    lastAction = nil; return
                }
            case "resumeInline":
                guard let button = views(pane.agentControlBar).compactMap({ $0 as? NSButton }).first(where: { $0.title == "继续" }) else {
                    throw ModelError.invalid("缺少内联继续按钮")
                }
                button.performClick(nil)
            case "integrate":
                if coordinator.authorized(pane) == nil { workspace.getAIAssistant().quickAuthorize(pane) }
                if workspace.agentAuthorization.pauses[pane.id] != nil { try coordinator.resume(pane) }
            case "reuse":
                let audit = pane.agentAudit
                coordinator.revoke(pane.id)
                checks["lastStaticGrantClosesCleanly"] = !workspace.agentAuthorization.active && workspace.agentAuthorization.excludedPaneIDs.isEmpty
                workspace.getAIAssistant().quickAuthorize(pane)
                checks["regrantReusesRecording"] = audit != nil && pane.agentAudit === audit && coordinator.authorized(pane) != nil
            case "all":
                workspace.agentAuthorization.scope = .all; workspace.agentAuthorization.activate(in: workspace)
                coordinator.refreshConnections(); coordinator.notify()
            case "addPane":
                workspace.newLocal()
                coordinator.refreshConnections()
            case "human": pane.sendManaged(Array((action["value"] ?? "").utf8))
            case "takeover": coordinator.revoke(pane.id)
            case "ctrl_c": pane.sendManaged([3])
            case "escape": pane.sendManaged([27]); pane.sendManaged([27])
            case "generation":
                if let audit = pane.agentAudit { previousAudits.append(audit) }
                pane.agentGeneration = UUID(); coordinator.refreshConnections()
                checks["oldGenerationDetached"] = pane.agentAudit == nil && coordinator.grants[pane.id] == nil && coordinator.authorized(pane) === workspace
            case "sensitive": coordinator.takeover(pane.id, reason: "synthetic sensitive input", interrupt: false); pane.agentSensitiveSend("fixture-password-测试")
            case "audit_end": coordinator.endRecording(pane)
            case "audit_fail": pane.agentAudit?.invalidate("合成写盘故障")
            default: break
            }
            try PrivateFile.write(Data(id.utf8), to: root.appendingPathComponent("ack"))
        } catch { try? PrivateFile.write(Data(("error:" + error.localizedDescription).utf8), to: root.appendingPathComponent("ack")) }
    }
    private func finish() {
        timer?.invalidate(); child = nil
        coordinator.disable()
        let audit = pane?.agentAudit
        if let pane { coordinator.endRecording(pane) }
        (previousAudits + [audit].compactMap { $0 }).forEach { $0.flush() }
        if let audit, let key = try? AgentAudit.key(directory: AgentPrivateStore.root, create: false) {
            do {
                var kinds = Set<String>(), output = Data(), visible = Data(), intents = [String: Int](), redacted = true
                var humanInput = Data(), redactedHumanWrites = 0
                var sealed = false
                for archive in previousAudits + [audit] {
                let complete = try AgentAudit.read(url: archive.url, key: key) { event in
                    kinds.insert(event.kind); if let bytes = event.bytes { output.append(bytes) }
                    if event.fields["source"]?.string == "human" {
                        if event.kind == "input_enqueued", let bytes = event.bytes { humanInput.append(bytes) }
                        if event.kind == "sensitive_input_redacted", event.bytes == nil { redactedHumanWrites += 1 }
                    }
                    if event.kind == "display", let bytes = event.bytes { visible.append(bytes) }
                    if event.kind == "execution_intent", let id = event.fields["operation"]?.string { intents[id, default: 0] += 1 }
                    if let data = try? JSONEncoder().encode(event), String(decoding: data, as: UTF8.self).contains("fixture-password-测试") { redacted = false }
                    return true
                }
                if archive === audit { sealed = complete }
                }
                checks["durableIntentsNeverDuplicated"] = !intents.isEmpty && intents.values.allSatisfy { $0 == 1 }
                let readingSuite = ProcessInfo.processInfo.environment["OSHELL_AGENT_RUNNER"]?.hasSuffix("test-agent-reading.py") == true
                if !readingSuite {
                    checks["manualPasswordWritesRedacted"] = redactedHumanWrites >= 3
                        && humanInput.range(of: Data("fixture-direct-".utf8)) == nil
                        && humanInput.range(of: Data("typed-secret".utf8)) == nil
                        && humanInput.range(of: Data("manual-after-auth".utf8)) != nil
                }
                let required = readingSuite ? ["baseline", "output", "display", "input_enqueued", "execution_intent", "mcp_request"] : ["baseline", "output", "display", "input_enqueued", "takeover", "execution_intent", "mcp_request", "request_rejected", "human_input_blocked"]
                checks["auditHasExpectedEvents"] = required.allSatisfy { kinds.contains($0) }
                checks["secretNotInAudit"] = redacted
                if readingSuite { checks["readingSuiteAuditSealed"] = audit.error == nil && sealed }
                else { checks["writeFailureNotMarkedComplete"] = audit.error != nil && !sealed }
                checks["auditQueueStayedBounded"] = audit.peakQueuedBytes <= AgentAudit.maximumQueuedBytes
                checks["chinesePreserved"] = String(decoding: output, as: UTF8.self).contains("中文")
                let displayText = String(decoding: visible, as: UTF8.self)
                checks["bootstrapPayloadRecordedSeparately"] = kinds.contains("integration_payload")
                checks["bootstrapScriptNotShownInTerminal"] = !displayText.contains("__oshell_mcp_supported=1") && !displayText.contains("__oshell_mcp_version-")
            } catch { checks["auditReadable"] = false }
        }
        do { try JSONSerialization.data(withJSONObject: ["passed": checks.values.allSatisfy { $0 }, "checks": checks], options: [.prettyPrinted, .sortedKeys]).write(to: output) } catch {}
        workspace.shutdown(); Self.retained = nil; NSApp.terminate(nil)
    }
}
