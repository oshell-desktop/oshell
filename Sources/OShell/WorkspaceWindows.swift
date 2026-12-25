// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

/// App-owned lifetime; terminals and input targets remain owned by one workspace.
final class WorkspaceWindows {
    private(set) var workspaces: [WorkspaceController]
    private(set) weak var active: WorkspaceController?
    let store: ConfigurationStore
    let updater: AppUpdater
    lazy var webDAV = WebDAVSync(windows: self)
    private(set) var syncStatusWindow: SyncStatusWindow?
    func showSyncStatus() {
        guard let active else { return }
        guard !PopupPresentation.blocksTopLevelPresentation(over: active.window) else {
            PopupPresentation.focusActiveModal()
            return
        }
        if syncStatusWindow == nil {
            syncStatusWindow = SyncStatusWindow(sync: webDAV) { [weak self] in self?.active?.showSyncPreferences() }
        }
        syncStatusWindow?.window?.appearance = active.window?.appearance
        syncStatusWindow?.showWindow(nil)
        syncStatusWindow?.window?.makeKeyAndOrderFront(nil)
    }
    var quickMenu: NSMenu?
    var commandMenu: NSMenu?
    var onActiveChanged: ((WorkspaceController?) -> Void)?
    private var quitting = false
    var openProtectedWorkspace: (() -> WorkspaceController?)?
    var workspaceReady: Bool { sharedConfiguration != nil }
    private var sharedConfiguration: Configuration? {
        didSet { if let sharedConfiguration { LocalTerminalTheme.publish(sharedConfiguration.preferences) } }
    }
    private var lastSyncError: String?

    init(initial: WorkspaceController) {
        store = initial.store; updater = initial.appUpdater; sharedConfiguration = initial.isSecurityUnlocked ? initial.configuration : nil
        workspaces = [initial]; active = initial; initial.windowCoordinator = self
        if let sharedConfiguration { LocalTerminalTheme.publish(sharedConfiguration.preferences) }
    }
    @discardableResult func requestWorkspaceWindow() -> WorkspaceController? {
        guard !quitting else { return nil }
        return workspaceReady ? newWindow() : openProtectedWorkspace?()
    }
    func acceptUnlockedWorkspace(_ workspace: WorkspaceController) {
        precondition(workspace.isSecurityUnlocked && workspace.store === store && !workspaceReady)
        sharedConfiguration = workspace.configuration
        for local in workspaces {
            local.receiveConfiguration(workspace.configuration)
            local.completeStartupUnlock(true)
        }
        workspaces.append(workspace); workspace.windowCoordinator = self
        activate(workspace)
    }
    @discardableResult func newWindow(localTerminal: Bool = false, startShell: Bool = true, localTheme: LocalTerminalTheme? = nil) -> WorkspaceController {
        let workspace = makeWindow(localTerminal: localTerminal, localTheme: localTheme)
        activate(workspace); workspace.show()
        if localTerminal && startShell { workspace.newLocal() }
        return workspace
    }

    /// Tab transfers need a registered destination before it can take focus.
    func makeWindow(localTerminal: Bool = false, localTheme: LocalTerminalTheme? = nil) -> WorkspaceController {
        precondition(localTerminal || workspaceReady)
        var configuration = sharedConfiguration ?? Configuration()
        localTheme?.apply(to: &configuration.preferences)
        let referenceWorkspace = (active?.isLocalTerminalWindow == localTerminal ? active : nil)
            ?? workspaces.last(where: { $0.isLocalTerminalWindow == localTerminal })
        let bindAutosave = referenceWorkspace == nil
        let workspace = WorkspaceController(store: store, configuration: configuration, localTerminalWindow: localTerminal, bindFrameAutosave: bindAutosave)
        workspace.windowCoordinator = self
        // Startup protection is app-wide; opening another window does not unlock
        // the password cache or bypass an explicitly locked credential vault.
        if workspaceReady { workspace.completeStartupUnlock(!workspace.loadFailed) }
        workspaces.append(workspace)
        if !bindAutosave {
            workspace.window?.setFrameAutosaveName("")
        }
        if let previous = referenceWorkspace?.window ?? active?.window, let window = workspace.window {
            let targetScreen = previous.screen
                ?? NSScreen.screens.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) })
                ?? NSScreen.main
            let visible = targetScreen?.visibleFrame ?? previous.frame
            if WindowSizePreferences.customSize != nil {
                WindowSizePreferences.apply(to: window, on: targetScreen)
            } else if !previous.styleMask.contains(.fullScreen) {
                let inherited = NSSize(width: min(previous.frame.width, visible.width),
                                       height: min(previous.frame.height, visible.height))
                window.setFrame(NSRect(origin: window.frame.origin, size: inherited), display: false)
            } else {
                let clamped = NSSize(width: min(window.frame.width, visible.width),
                                     height: min(window.frame.height, visible.height))
                window.setFrame(NSRect(origin: window.frame.origin, size: clamped), display: false)
            }
            if previous.styleMask.contains(.fullScreen) {
                let centered = NSPoint(x: round(visible.midX - window.frame.width / 2),
                                       y: round(visible.midY - window.frame.height / 2))
                window.setFrameOrigin(centered)
            } else {
                var nextX = previous.frame.minX + 28
                var nextY = previous.frame.minY - 28
                if nextX + window.frame.width > visible.maxX || nextY < visible.minY {
                    nextX = min(visible.minX + 28, max(visible.minX, visible.maxX - window.frame.width))
                    nextY = max(visible.minY, visible.maxY - window.frame.height - 28)
                }
                window.setFrameOrigin(NSPoint(x: nextX, y: nextY))
            }
        } else if let window = workspace.window, NSScreen.screens.count > 1,
                  let mouseScreen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) }),
                  window.screen !== mouseScreen {
            let visible = mouseScreen.visibleFrame
            let size = NSSize(width: min(window.frame.width, visible.width),
                              height: min(window.frame.height, visible.height))
            let origin = NSPoint(x: round(visible.midX - size.width / 2),
                                 y: round(visible.midY - size.height / 2))
            window.setFrame(NSRect(origin: origin, size: size), display: false)
            if bindAutosave {
                window.saveFrame(usingName: workspace.frameAutosaveKey)
            }
        }
        return workspace
    }
    func activate(_ workspace: WorkspaceController) {
        guard workspaces.contains(where: { $0 === workspace }) else { return }
        // Returning from another app does not change menu ownership. Reassigning
        // these properties rebuilds the entire session/link/command menus.
        if active === workspace, workspace.quickMenu === quickMenu, workspace.commandMenu === commandMenu { return }
        active = workspace; updater.useWorkspace(workspace); onActiveChanged?(workspace)
        // Menu-bar actions must never retain or target the first/closed window.
        func retarget(_ menu: NSMenu) {
            for item in menu.items {
                if item.target is WorkspaceController || (item.target == nil && item.action.map { workspace.responds(to: $0) } == true) { item.target = workspace }
                if let submenu = item.submenu { retarget(submenu) }
            }
        }
        if let menu = NSApp.mainMenu { retarget(menu) }
        for other in workspaces where other !== workspace { other.quickMenu = nil; other.commandMenu = nil }
        workspace.quickMenu = quickMenu; workspace.commandMenu = commandMenu
    }
    func remove(_ workspace: WorkspaceController) {
        let autosaveKey = workspace.frameAutosaveKey
        if workspace.window?.frameAutosaveName == autosaveKey {
            if workspace.window?.styleMask.contains(.fullScreen) == false {
                workspace.window?.saveFrame(usingName: autosaveKey)
            }
            workspace.window?.setFrameAutosaveName("")
        }
        workspace.quickMenu = nil; workspace.commandMenu = nil
        workspaces.removeAll { $0 === workspace }
        if active === workspace {
            active = nil
            if let next = workspaces.last { activate(next); next.show() }
            else {
                syncStatusWindow?.close(); syncStatusWindow = nil
                updater.useWorkspace(nil); onActiveChanged?(nil)
                func clear(_ menu: NSMenu) {
                    for item in menu.items {
                        if item.target is WorkspaceController { item.target = nil }
                        if let submenu = item.submenu { clear(submenu) }
                    }
                }
                if let menu = NSApp.mainMenu { clear(menu) }
                quickMenu?.removeAllItems(); commandMenu?.removeAllItems()
            }
        }
        let sameKind = workspaces.filter { $0.isLocalTerminalWindow == workspace.isLocalTerminalWindow }
        if !sameKind.isEmpty, !sameKind.contains(where: { $0.window?.frameAutosaveName == autosaveKey }) {
            let successor = (active?.isLocalTerminalWindow == workspace.isLocalTerminalWindow ? active : nil) ?? sameKind.last
            if let successorWindow = successor?.window {
                let preservedFrame = successorWindow.frame
                if !successorWindow.styleMask.contains(.fullScreen) {
                    successorWindow.saveFrame(usingName: autosaveKey)
                }
                _ = successorWindow.setFrameAutosaveName(autosaveKey)
                if !successorWindow.styleMask.contains(.fullScreen), successorWindow.frame != preservedFrame {
                    successorWindow.setFrame(preservedFrame, display: false)
                    successorWindow.saveFrame(usingName: autosaveKey)
                }
            }
        }
        workspace.windowCoordinator = nil
    }
    func publish(_ configuration: Configuration, from source: WorkspaceController) {
        guard workspaceReady, source.isSecurityUnlocked else { return }
        sharedConfiguration = configuration
        for workspace in workspaces where workspace !== source { workspace.receiveConfiguration(configuration) }
        webDAV.schedule(localChanges: true)
    }
    func reloadSharedConfiguration(interactive: Bool) {
        guard let current = sharedConfiguration, !quitting, NSApp.modalWindow == nil, !workspaces.contains(where: { $0.window?.attachedSheet != nil }) else { return }
        if store.encryptedStorage && store.masterPassword == nil {
            guard interactive, let master = PasswordVault.shared.masterForImport(hasSavedPasswords: true) else { return }
            store.masterPassword = master
        }
        if webDAV.syncEnabled { webDAV.sync(interactive: interactive); return }
        if SharedConflictDrafts.exists(for: store) {
            if interactive { active?.resolvePendingSharedConflicts() }
            return
        }
        do {
            let changed = try store.reloadIfChanged { [self] config in
                guard config.masterPasswordVerifier == current.masterPasswordVerifier,
                      config.hasMasterPassword == current.hasMasterPassword else {
                    throw ModelError.invalid("共享数据的主密码保护已改变，请退出并重新打开 OShell，以新的主密码解锁。当前配置不会覆盖共享数据。")
                }
                guard !updater.isBusy || config.preferences.updateRepository == current.preferences.updateRepository else { throw ModelError.invalid("更新正在进行，请完成更新后再加载共享配置。") }
                if store.requiresMasterProtection { try SharingProtection.require(config) }
                let ids = Set(ConfigurationCredentials.profiles(in: config).compactMap { $0.encryptedPassword?.localKeyID })
                guard ids.count <= 1 else { throw ModelError.invalid("共享密码与本机密钥不一致，请等待同步完成。") }
                if let id = ids.first { _ = try LocalCredentialStore(directory: store.url.deletingLastPathComponent()).load(expectedID: id, repairPermissions: true) }
            }
            if let changed {
                sharedConfiguration = changed
                PasswordVault.shared.acceptSharedConfiguration(changed)
                ApplicationAppearance.apply(changed.preferences.interfaceTheme)
                workspaces.forEach { $0.receiveConfiguration(changed) }
                ShortcutRuntime.install(changed.preferences.keyboardShortcuts)
                try updater.configure()
            }
            lastSyncError = nil
            if interactive { Dialogs.message(changed == nil ? "本机已下载的数据没有新变化。" : "已载入共享数据，现有连接继续运行。") }
        } catch {
            let message = error.localizedDescription
            if interactive || lastSyncError != message { lastSyncError = message; Dialogs.message(message) }
        }
    }
    func externalWorkspace() -> WorkspaceController? {
        guard !quitting else { return nil }
        if let active, !active.isLocalTerminalWindow { return active }
        return workspaces.last { !$0.isLocalTerminalWindow } ?? requestWorkspaceWindow()
    }
    func canQuit(forUpdate: Bool = false) -> Bool {
        if !OShellAppPair.ownsLocalWindows && LocalTerminalUpdate.shared.isInstalling {
            guard Dialogs.confirm("正在安装 oTerm…",
                                  text: "OShell 正在完成 oTerm 安装与镜像卸载。选择「等待并退出」将等待安装收尾后再退出，避免产生残缺应用或未卸载镜像。",
                                  action: "等待并退出", terminalOperation: true) else { return false }
        }
        let running = workspaces.reduce(0) { $0 + $1.activeProcessCount }
        let files = workspaces.reduce(0) { $0 + $1.activeFileOperationCount }
        if running > 0 || files > 0 {
            guard Dialogs.confirm(forUpdate ? "安装更新并重新启动？" : (OShellAppPair.ownsLocalWindows ? "退出 oTerm？" : "退出 OShell？"),
                                  text: "全部 \(workspaces.count) 个窗口中的 \(running) 个终端连接和 \(files) 个文件操作会结束。",
                                  action: forUpdate ? "关闭会话并更新" : "退出", terminalOperation: true) else { return false }
        }
        quitting = true; if workspaceReady { webDAV.cancel() }; syncStatusWindow?.close(); syncStatusWindow = nil
        workspaces.forEach { $0.shutdown() }
        return true
    }
}
