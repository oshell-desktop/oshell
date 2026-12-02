// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import OShellCore

struct WorkspaceAgentAuthorization {
    var active = false
    var scope: QuickSendScope = .current
    var clientID: UUID?
    var defaultPermission: AgentPermission = .assist
    var anchoredPaneID: UUID?, anchoredTabID: UUID?
    var selectedGroupIDs = Set<UUID>(), selectedPaneIDs = Set<UUID>()
    var extraGrantedPaneIDs = Set<UUID>(), excludedPaneIDs = Set<UUID>()
    var permissionOverrides = [UUID: AgentPermission]()
    var pauses = [UUID: String]()

    mutating func activate(in workspace: WorkspaceController) {
        anchoredPaneID = workspace.selectedTab?.activePane.id
        anchoredTabID = workspace.selectedTab?.id
        if scope == .currentGroup { selectedGroupIDs = Set([workspace.currentQuickSendGroupID].compactMap { $0 }) }
        active = true
    }

    func panes(in workspace: WorkspaceController, preview: Bool = false) -> [TerminalPane] {
        guard workspace.isSecurityUnlocked, active || preview else { return [] }
        let panes = workspace.inputPanes
        let ids: Set<UUID>
        switch scope {
        case .current:
            ids = Set([active ? anchoredPaneID : workspace.selectedTab?.activePane.id].compactMap { $0 })
        case .tab:
            let tabID = active ? anchoredTabID : workspace.selectedTab?.id
            ids = Set(workspace.tabs.first { $0.id == tabID }?.layout.panes.map(\.id) ?? [])
        case .currentGroup, .selectedGroups:
            let groups = scope == .currentGroup && !active ? Set([workspace.currentQuickSendGroupID].compactMap { $0 }) : selectedGroupIDs
            ids = Set(workspace.quickSendGroups.filter { groups.contains($0.id) }.flatMap { $0.panes.map(\.id) })
        case .all: ids = Set(panes.map(\.id))
        case .visible:
            ids = Set(panes.filter { $0.view.window != nil && !$0.view.isHiddenOrHasHiddenAncestor && !$0.view.visibleRect.isEmpty }.map(\.id))
        case .selected: ids = selectedPaneIDs
        }
        let effective = ids.union(extraGrantedPaneIDs).subtracting(excludedPaneIDs)
        return panes.filter { effective.contains($0.id) && $0.agentEligible }
    }
}
