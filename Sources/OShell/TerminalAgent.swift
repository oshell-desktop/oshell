// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftTerm
import OShellCore

extension TerminalPane {
    func refreshAgentControlStatus() {
        let coordinator = AgentCoordinator.shared
        let workspace = coordinator.authorized(self)
        agentControlBar.isHidden = workspace == nil
        guard let workspace else { agentControlHeight.constant = 0; return }
        if agentHUD == nil { agentHUD = AgentPaneHUD(pane: self) }
        let pending = coordinator.current(id)?.state == "pending_approval"
        agentControlHeight.constant = pending ? 64 : 28
        agentHUD?.update(workspace: workspace)
    }
    func sensitiveInput() {
        let coordinator = AgentCoordinator.shared
        coordinator.takeover(id, reason: "用户进入敏感输入", interrupt: false)
        let alert = PopupAlert(); alert.messageText = "敏感输入 · " + title
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24)); alert.accessoryView = field
        alert.addButton(withTitle: "发送并回车"); alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { agentSensitiveSend(field.stringValue); field.stringValue = "" }
    }
    var agentEligible: Bool { !isBlank && connectionIsActive && (profile.kind == .local || profile.kind == .ssh && sessionReady) && !isTransferring }
    func agentScreen() -> String {
        let model = terminal.getTerminal()
        var bytes = Data()
        for row in 0..<min(model.rows, 200) {
            let line = model.getLine(row: row)?.translateToString(trimRight: true, skipNullCellsFollowingWide: true, characterProvider: { model.getCharacter(for: $0) }) ?? ""
            bytes.append(Data((line + "\n").utf8).prefix(max(0, 16_384 - bytes.count)))
            if bytes.count == 16_384 { break }
        }
        return agentOutputRedactor.text(String(decoding: bytes, as: UTF8.self))
    }
    func agentBaseline() -> String { agentOutputRedactor.text(terminal.getTerminal().auditBaselineANSI()) }
    func protectSensitiveInput() {
        guard !agentSensitiveObservationBlocked else { return }
        agentSensitiveObservationBlocked = true
        let coordinator = AgentCoordinator.shared
        if coordinator.current(id) != nil {
            coordinator.takeover(id, reason: "敏感输入保护中", interrupt: false)
        } else if coordinator.authorized(self) != nil {
            coordinator.notify()
        }
    }
    func agentWillSend(_ bytes: Data, writeID: Int) -> Bool {
        if !sendingTargetPassword { targetPrompt?.cancel() }
        if agentInputKind == nil {
            if AgentCoordinator.shared.locksInput(id) { return false }
            if let runtime = AgentCoordinator.shared.grants[id], runtime.integrated, bytes.contains(13) || bytes.contains(10) {
                runtime.humanCommandPending = true
            }
        }
        guard let audit = agentAudit else { return true }
        var sensitive = agentInputKind == "sensitive"
        if agentInputKind == nil && (agentRedactingAuthenticationInput || RemoteHostIdentity.isAuthenticationPrompt(terminal.getTerminal().getCursorLineText())) {
            protectSensitiveInput()
            sensitive = true
        }
        if sensitive {
            // Keep fragmented typing and paste redacted even if the prompt is redrawn.
            agentRedactingAuthenticationInput = !bytes.contains(13) && !bytes.contains(10)
        }
        let accepted = audit.append(.init(kind: sensitive ? "sensitive_input_redacted" : "input_enqueued", fields: ["source": .string(agentInputKind ?? "human"), "write_id": .number(writeID), "operation": agentOperation.map { .string($0.uuidString) } ?? .null], bytes: sensitive ? nil : bytes))
        if !accepted, agentInputKind == "agent" || agentInputKind == "integration" { return false }
        return true // Audit failure never disconnects or disables human control.
    }
    func agentSend(_ bytes: Data, kind: String) {
        guard agentEligible else { return }
        agentInputKind = kind; defer { agentInputKind = nil }
        terminal.process.send(data: Array(bytes)[...])
    }
    func agentSensitiveSend(_ secret: String) {
        do {
            guard !secret.contains("\n"), !secret.contains("\r"), !secret.contains("\0") else { throw ModelError.invalid("敏感输入不能包含换行或控制字符。") }
            try agentOutputRedactor.add(secret); try agentDisplayRedactor.add(secret)
            protectSensitiveInput()
            agentSend(Data((secret + "\r").utf8), kind: "sensitive")
        } catch { Dialogs.message(error.localizedDescription) }
    }
    func agentConnectionEnded(_ reason: String, waitForOutput: Bool = false) {
        if waitForOutput, !terminal.process.outputDrained, let audit = agentAudit {
            AgentCoordinator.shared.retire(id, reason: reason)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak audit] in
                guard let self, let audit, self.agentAudit === audit else { return }
                self.agentConnectionEnded(reason, waitForOutput: true)
            }
            return
        }
        terminal.process.deliveryPaused = false
        if !terminal.process.outputDrained && !ended { agentAudit?.append(.init(kind: "gap", fields: ["reason": .string("关闭终端时尚未确认 PTY 输出 EOF，尾部不能声称完整。")])) }
        agentAudit?.append(.init(kind: "output", bytes: agentOutputRedactor.finish()))
        agentAudit?.append(.init(kind: "display", bytes: agentDisplayRedactor.finish()))
        AgentCoordinator.shared.retire(id, reason: reason)
        agentAudit?.finish(reason: reason); agentAudit = nil; agentAuditGeneration = nil
        agentGeneration = UUID(); agentOperation = nil; agentSensitiveObservationBlocked = false
        agentRedactingAuthenticationInput = false
        AgentCoordinator.shared.workspace(for: id)?.agentAuthorization.pauses[id] = nil
    }
}
