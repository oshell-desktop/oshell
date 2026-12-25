// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

final class WorkspaceController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    weak var windowCoordinator: WorkspaceWindows? { didSet { if !isLocalTerminalWindow { refreshSyncStatusButton() } } }
    private lazy var standaloneUpdater = AppUpdater(workspace: self)
    var appUpdater: AppUpdater { windowCoordinator?.updater ?? standaloneUpdater }
    let isLocalTerminalWindow: Bool
    let store: ConfigurationStore
    var configuration: Configuration
    private(set) var configurationRevision = 0
    private var sessionManager: SessionManager?
    private let quickButton = NSPopUpButton(frame: .zero, pullsDown: true)
    var quickMenu: NSMenu? { didSet { rebuildQuickLinks() } }
    private let tabStrip = TabStripView()
    let sessionLinkBar = SessionLinkBar()
    var sessionLinkHeight: NSLayoutConstraint!
    let syncStatusButton = SyncStatusButton()
    let globalProxyButton = NSButton()
    var agentAuthorization = WorkspaceAgentAuthorization()
    let aiButton = NSButton(title: "MCP", target: nil, action: nil)
    var aiHost: AIWorkspaceHost?
    var loadedAI: AgentControlView?
    let sessionPropertiesControl = SessionPropertiesControl(frame: .zero), updateButton = NSButton()
    let splitButton = NSPopUpButton(frame: .zero, pullsDown: true)
    let tabGroupButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let arrangementButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let splitArrangementButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private(set) var arrangement: TabArrangement = .tabs
    private var arrangingView: TabArrangementView?
    let idleMemoryReclaimer = IdleMemoryReclaimer()
    let clockView = TerminalClockView()
    let terminalHost = TabDropHost()
    let windowDropHost = TabDropHost()
    let sessionSidebar = SessionSidebar(), sessionSidebarButton = NSButton()
    var sessionSidebarVisible = SessionSidebarPreferences.visible
    weak var sidebarContainer: NSView?
    weak var workspaceCardsHost: WorkspaceCardsHostView?
    var sidebarWidth: NSLayoutConstraint?
    var isDeepFocus = false
    var isFocusFullscreen = false
    var focusFullscreenRequested = false
    var fullscreenTransitionInProgress = false
    var fullscreenWindowState: FullscreenWindowState?
    var normalWorkspaceTop: NSLayoutConstraint?, focusWorkspaceTop: NSLayoutConstraint?
    weak var topToolbar: WorkspaceToolbar?
    var modernHeaderBar: ModernHeaderToolbarView?
    private let toolbarSurface = InterfaceSurfaceView()
    weak var topDivider: NSView?
    var customTabLayout: TabGroupNode?
    var activeTabGroupID: UUID?
    var groupStrips = [(TabGroupNode, TabStripView)]()
    private var tabStripHeight: NSLayoutConstraint!
    private let composerHost = NSView()
    private(set) var loadedComposer: CommandComposer?
    var composer: CommandComposer {
        if let loadedComposer { return loadedComposer }
        let view = CommandComposer(); view.isHidden = true
        view.onTargets = { [weak self] in self?.chooseComposerTargets() }
        view.onSend = { [weak self] text, append in self?.sendComposed(text, appendReturn: append) }
        view.onClose = { [weak self] in self?.toggleComposer() }
        view.translatesAutoresizingMaskIntoConstraints = false; composerHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: composerHost.leadingAnchor), view.trailingAnchor.constraint(equalTo: composerHost.trailingAnchor),
            view.topAnchor.constraint(equalTo: composerHost.topAnchor), view.bottomAnchor.constraint(equalTo: composerHost.bottomAnchor)])
        loadedComposer = view
        return view
    }
    var composerHeight: NSLayoutConstraint!
    var composerTargets = Set<UUID>()
    var syncTargets = Set<UUID>()
    lazy var quickSendBar = QuickSendBar()
    var quickSendScope: QuickSendScope = .current
    var quickSendSelected = Set<UUID>()
    var quickSendSelectedGroups = Set<UUID>()
    let defaultQuickSendGroupID = UUID()
    var quickSendHeight: NSLayoutConstraint!
    private var quickSendVisibilityObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var updateStateObserver: NSObjectProtocol?
    private var fontsObserver: NSObjectProtocol?
    private var syncStateObserver: NSObjectProtocol?
    private var visualThemeObserver: NSObjectProtocol?
    private weak var welcomeBrandIcon: NSImageView?
    private var quickSendRefreshPending = false
    let syncIndicator = NSTextField(labelWithString: "")
    let stopSyncButton = NSButton()
    var commandManager: QuickCommandManager?
    var highlightManager: HighlightManager?
    var fileWindows = [RemoteFileWindow]()
    var fileHost: FileWorkspaceHost?
    var commandMenu: NSMenu? { didSet { rebuildCommandMenu() } }
    private final class WelcomeSurfaceView: InterfaceSurfaceView {
        var onResize: (() -> Void)?
        override func setFrameSize(_ newSize: NSSize) {
            let changed = frame.size != newSize
            super.setFrameSize(newSize)
            if changed {
                onResize?()
                needsLayout = true
                layoutSubtreeIfNeeded()
            }
        }
    }
    private let welcome = WelcomeSurfaceView()
    let welcomeLaunchpad = WelcomeLaunchpadView()
    private let recordButton = NSButton()
    private(set) var tabs = [TerminalTab]()
    private var tabHistory = [UUID]()
    private(set) var selectedTab: TerminalTab? {
        didSet {
            guard selectedTab !== oldValue else { return }
            tabHistory.removeAll { id in id == selectedTab?.id || !tabs.contains(where: { $0.id == id }) }
            if let selectedTab { tabHistory.insert(selectedTab.id, at: 0) }
        }
    }
    var loadFailed = false
    private(set) var isSecurityUnlocked = false
    private var startupDecision: Bool?
    private var pinsObserver: NSObjectProtocol?
    private var globalProxyObserver: NSObjectProtocol?
    private var titleSettingsObserver: NSObjectProtocol?
    private var startupWaiters = [(Bool) -> Void]()
    let masterWarning = NSView()
    var masterWarningHeight: NSLayoutConstraint!
    func whenStartupUnlocked(_ completion: @escaping (Bool) -> Void) {
        if let startupDecision { completion(startupDecision) } else { startupWaiters.append(completion) }
    }
    func completeStartupUnlock(_ allowed: Bool) {
        guard startupDecision == nil else { return }
        if allowed && !loadFailed { BiometricUnlock.shared.invalidateIfChanged(configuration) }
        startupDecision = allowed; isSecurityUnlocked = allowed
        if allowed, !loadFailed, !isLocalTerminalWindow {
            AgentCoordinator.shared.register(self)
        }
        // Protected startup builds the toolbar while locked. Refresh as soon as
        // unlock completes, even when there are no tabs or updater notifications.
        // Unprotected startup may reach here before buildInterface().
        if topToolbar != nil { refreshToolbarActions(); refreshSyncStatusButton(); refreshSessionSidebar(); refreshWelcomeLaunchpad() }
        let callbacks = startupWaiters; startupWaiters.removeAll()
        callbacks.forEach { $0(allowed) }
    }
    static func frameAutosaveKey(localTerminal: Bool) -> String {
        if localTerminal { return "OShell.localTerminal" }
        return CommandLine.arguments.contains("--memory-profile") ? "OShell.memory-profile" : "OShell.main"
    }
    var frameAutosaveKey: String { Self.frameAutosaveKey(localTerminal: isLocalTerminalWindow) }
    init(store: ConfigurationStore, configuration snapshot: Configuration? = nil, localTerminalWindow: Bool = false, bindFrameAutosave: Bool = true) {
        isLocalTerminalWindow = localTerminalWindow
        self.store = store
        if let snapshot { configuration = snapshot }
        else if localTerminalWindow { configuration = Configuration() }
        else {
            do { configuration = try store.load() }
            catch { configuration = Configuration(); loadFailed = true }
        }
        let window = WorkspaceWindow(contentRect: NSRect(origin: .zero, size: localTerminalWindow ? NSSize(width: 880, height: 520) : WindowSizePreferences.defaultSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "OShell"; window.minSize = localTerminalWindow ? NSSize(width: 320, height: 180) : NSSize(width: 760, height: 460)
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false; window.titlebarAppearsTransparent = true
        super.init(window: window)
        window.contentView = windowDropHost
        if localTerminalWindow {
            buildLocalTerminalInterface()
        } else {
            configureExternalTabDrop(on: windowDropHost)
            PasswordVault.shared.configureLocalStorage(directory: store.url.deletingLastPathComponent())
            PasswordVault.shared.configureProtection(configuration, reconcileBiometrics: false)
            if !loadFailed && !configuration.hasMasterPassword && !store.requiresMasterProtection { completeStartupUnlock(true) }
        }
        window.delegate = self; window.center()
        if bindFrameAutosave {
            window.setFrameAutosaveName(Self.frameAutosaveKey(localTerminal: localTerminalWindow))
        }
        WindowSizePreferences.apply(to: window)
        quickSendScope = configuration.preferences.quickSendScope
        ApplicationAppearance.apply(configuration.preferences.interfaceTheme)
        ShortcutRuntime.current = SessionSidebarPreferences.shortcuts(configuration.preferences.keyboardShortcuts)
        titleSettingsObserver = NotificationCenter.default.addObserver(forName: SessionTitleSettings.didChange, object: nil, queue: .main) { [weak self] _ in self?.refreshSessionTitleDisplays() }
        fontsObserver = NotificationCenter.default.addObserver(forName: UserTerminalFonts.changed, object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            self.inputPanes.forEach { $0.apply(self.configuration.preferences) }
            if self.isSecurityUnlocked, note.object as? Bool == true { self.windowCoordinator?.webDAV.schedule(localChanges: true) }
        }
        guard !isLocalTerminalWindow else { return }
        buildInterface(); rebuildQuickLinks(); refreshSelection()
        quickSendVisibilityObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.quickSendScope == .visible, let clip = note.object as? NSClipView, clip.window === self.window, !self.quickSendRefreshPending else { return }
            self.quickSendRefreshPending = true
            DispatchQueue.main.async { [weak self] in self?.quickSendRefreshPending = false; self?.refreshQuickSendBar() }
        }
        updateStateObserver = NotificationCenter.default.addObserver(forName: AppUpdater.stateDidChange, object: nil, queue: .main) { [weak self] _ in self?.refreshUpdateButton() }
        syncStateObserver = NotificationCenter.default.addObserver(forName: WebDAVSync.statusDidChange, object: nil, queue: .main) { [weak self] note in
            guard let self, let sync = note.object as? WebDAVSync, sync === self.windowCoordinator?.webDAV else { return }
            self.refreshSyncStatusButton()
        }
        pinsObserver = NotificationCenter.default.addObserver(forName: SessionPins.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.sessionManager?.reload(); self?.refreshSessionSidebar(); self?.refreshWelcomeLaunchpad()
        }
        globalProxyObserver = NotificationCenter.default.addObserver(forName: GlobalProxySettings.didChange, object: nil, queue: .main) { [weak self] _ in self?.refreshGlobalProxyButton(); self?.rebuildQuickLinks() }
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main) { [weak self] _ in self?.markSelectedOutputRead() }
        visualThemeObserver = NotificationCenter.default.addObserver(forName: WorkspaceVisualThemePreferences.didChange, object: nil, queue: .main) { [weak self] _ in self?.refreshTerminalChrome() }
        applyWorkspaceVisualTheme()
    }
    deinit {
        if let visualThemeObserver { NotificationCenter.default.removeObserver(visualThemeObserver) }
        if let fontsObserver { NotificationCenter.default.removeObserver(fontsObserver) }
        if let pinsObserver { NotificationCenter.default.removeObserver(pinsObserver) }
        if let globalProxyObserver { NotificationCenter.default.removeObserver(globalProxyObserver) }
        if let titleSettingsObserver { NotificationCenter.default.removeObserver(titleSettingsObserver) }
        if let quickSendVisibilityObserver { NotificationCenter.default.removeObserver(quickSendVisibilityObserver) }
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        if let updateStateObserver { NotificationCenter.default.removeObserver(updateStateObserver) }
        if let syncStateObserver { NotificationCenter.default.removeObserver(syncStateObserver) }
    }
    func windowDidBecomeMain(_ notification: Notification) { windowCoordinator?.activate(self) }
    func windowDidBecomeKey(_ notification: Notification) { markSelectedOutputRead() }
    private var survivingFileWindowOwner: WorkspaceController? {
        guard !isLocalTerminalWindow, let windows = windowCoordinator else { return nil }
        if let active = windows.active, active !== self, !active.isLocalTerminalWindow, active.isSecurityUnlocked, !active.loadFailed {
            return active
        }
        return windows.workspaces.last { $0 !== self && !$0.isLocalTerminalWindow && $0.isSecurityUnlocked && !$0.loadFailed }
    }
    private func transferStandaloneFileWindowsIfPossible() {
        guard let destination = survivingFileWindowOwner else { return }
        var remaining = [RemoteFileWindow]()
        for manager in fileWindows {
            if manager.isDocked {
                remaining.append(manager)
            } else {
                manager.reassignWorkspace(destination)
                if !destination.fileWindows.contains(where: { $0 === manager }) {
                    destination.fileWindows.append(manager)
                }
            }
        }
        fileWindows = remaining
    }
    func windowWillClose(_ notification: Notification) {
        transferStandaloneFileWindowsIfPossible()
        shutdown()
        if let closingWindow = window {
            if closingWindow.styleMask.contains(.fullScreen) {
                let surface = InterfaceSurfaceView(frame: closingWindow.contentView?.bounds ?? .zero)
                surface.surfaceColor = closingWindow.backgroundColor
                closingWindow.contentView = surface
            } else {
                closingWindow.contentView = nil
            }
        }
        windowCoordinator?.remove(self)
    }
    func windowDidMiniaturize(_ notification: Notification) { inputPanes.forEach { $0.updateDisplayResourceLifecycle() } }
    func windowDidDeminiaturize(_ notification: Notification) {
        inputPanes.forEach { $0.updateDisplayResourceLifecycle() }
        markSelectedOutputRead()
    }
    var isObservingSelectedTab: Bool { NSApp.isActive && window?.isKeyWindow == true && window?.isVisible == true && window?.isMiniaturized == false }
    func markSelectedOutputRead() {
        guard isObservingSelectedTab, let selectedTab, selectedTab.hasUnreadOutput else { return }
        selectedTab.markOutputRead(); refreshTabTitles()
    }
    func windowDidResize(_ notification: Notification) {
        guard !isLocalTerminalWindow else { return }
        (topToolbar?.enclosingScrollView as? WorkspaceToolbarHost)?.refreshPresentation()
        modernHeaderBar?.needsLayout = true
        (window as? WorkspaceWindow)?.alignFusedTrafficLights()
        if sessionSidebarVisible, !isFocusFullscreen, let host = workspaceCardsHost, host.bounds.width > 0 {
            let maxAllowed = min(380, max(200, host.bounds.width - 440))
            sidebarWidth?.constant = min(maxAllowed, SessionSidebarPreferences.width)
        }
        refreshQuickSendBar()
    }
    func windowDidChangeBackingProperties(_ notification: Notification) {
        guard !isLocalTerminalWindow else { return }
        (window as? WorkspaceWindow)?.alignFusedTrafficLights()
    }
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        // Native zoom remembers/restores the user frame, without entering a
        // fullscreen Space. Fill only this screen's menu/Dock-safe work area.
        window.screen?.visibleFrame ?? newFrame
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    var canUseTerminalWindow: Bool { isLocalTerminalWindow || isSecurityUnlocked }
    func show() {
        guard canUseTerminalWindow else { return }
        #if OSHELL_TEST_HARNESS
        if AppTestHarness.background { return }
        #endif
        showWindow(nil); window?.makeKeyAndOrderFront(nil)
    }
    private func iconButton(_ title: String, _ icon: WorkspaceToolbarIcon, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.image = icon.image
        button.imagePosition = .imageLeading; button.bezelStyle = .texturedRounded; button.controlSize = .regular
        return button
    }
    private func buildInterface() {
        guard let content = window?.contentView else { return }
        let new = iconButton("新建", .newSession, #selector(newSession))
        let connect = iconButton("会话管理", .catalog, #selector(showSessionManager))
        connect.toolTip = "会话管理（Esc 关闭）"
        quickButton.bezelStyle = .texturedRounded; quickButton.setAccessibilityLabel("快捷连接")
        quickButton.identifier = .init("toolbar.quickConnect"); quickButton.toolTip = "快捷连接：收藏会话与快速切换"
        quickButton.imagePosition = .imageOnly; quickButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        connect.identifier = .init("toolbar.sessionManager"); new.identifier = .init("toolbar.newSession")
        let local = iconButton("本地", .local, #selector(newLocal))
        local.identifier = .init("toolbar.local")
        let files = iconButton("文件管理", .files, #selector(showFiles))
        files.identifier = .init("toolbar.fileManager")
        files.setAccessibilityLabel("文件管理")
        files.toolTip = "文件管理：使用当前 SSH 连接打开 SFTP，或选择其他 SFTP / FTP 会话"
        for (button, grouped) in [(arrangementButton, true), (splitArrangementButton, false)] {
            button.bezelStyle = .texturedRounded; button.imagePosition = .imageOnly
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.identifier = .init(grouped ? "toolbar.groupArrangement" : "toolbar.paneArrangement")
            button.setAccessibilityLabel(grouped ? "分组排列" : "分屏排列")
            button.toolTip = grouped ? "每个标签拆成一个独立分组并排列" : "共用标签栏，同时排列显示各标签内容"
            let menu = NSMenu()
            menu.addItem(withTitle: grouped ? "分组排列" : "分屏排列", action: nil, keyEquivalent: "").image = (grouped ? WorkspaceToolbarIcon.groupArrangement : .paneArrangement).image
            for mode in TabArrangement.allCases {
                let item = menu.addItem(withTitle: mode.title, action: grouped ? #selector(changeArrangement(_:)) : #selector(changeSplitArrangement(_:)), keyEquivalent: "")
                item.tag = mode.rawValue; item.target = self; item.toolTip = mode.hint
            }
            button.menu = menu
        }
        tabGroupButton.bezelStyle = .texturedRounded; tabGroupButton.setAccessibilityLabel("标签组")
        tabGroupButton.identifier = .init("toolbar.tabGroups"); tabGroupButton.imagePosition = .imageOnly
        tabGroupButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        tabGroupButton.toolTip = "新建、命名和显示/隐藏标签组；隐藏不会断开连接"
        let tools = NSPopUpButton(frame: .zero, pullsDown: true); tools.bezelStyle = .texturedRounded
        tools.identifier = .init("toolbar.tools"); tools.imagePosition = .imageOnly
        tools.widthAnchor.constraint(equalToConstant: 44).isActive = true
        tools.setAccessibilityLabel("工具"); tools.toolTip = "工具：专注模式、快速发送、同步输入与突出显示"
        let toolsMenu = NSMenu(); toolsMenu.addItem(withTitle: "工具", action: nil, keyEquivalent: "").image = WorkspaceToolbarIcon.tools.image
        for (title, symbol, action) in [
            ("会话列表", "sidebar.left", #selector(toggleSessionSidebar)),
            ("专注全屏", "arrow.up.left.and.arrow.down.right", #selector(toggleFocusFullscreen)),
            ("全心专注", "viewfinder", #selector(toggleDeepFocus)),
            ("快捷链接栏", "link", #selector(toggleSessionLinkBar)),
            ("快速发送栏", "paperplane", #selector(toggleQuickSendBar)),
            ("撰写窗", "square.and.pencil", #selector(toggleComposer)),
            ("同步输入…", "keyboard", #selector(configureSyncInput)),
            ("停止同步输入", "stop.circle", #selector(stopSyncInput)),
            ("快速命令管理器…", "list.bullet.rectangle", #selector(showQuickCommands)),
            ("文件管理…", "folder", #selector(showFiles)),
            ("突出显示集…", "highlighter", #selector(showHighlights))
        ] {
            let item = toolsMenu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        }
        tools.menu = toolsMenu
        let find = iconButton("搜索", .search, #selector(findInTerminal))
        recordButton.title = "记录"; recordButton.target = self; recordButton.action = #selector(toggleLogging)
        recordButton.image = WorkspaceToolbarIcon.record.image
        find.identifier = .init("toolbar.search"); recordButton.identifier = .init("toolbar.record")
        recordButton.imagePosition = .imageLeading; recordButton.bezelStyle = .texturedRounded
        let settings = iconButton("", .settings, #selector(showPreferences)); settings.imagePosition = .imageOnly; settings.toolTip = "设置"; settings.identifier = .init("toolbar.settings"); settings.setAccessibilityLabel("设置")
        configurePropertyButtons(); configureSyncStatusButton()
        configureGlobalProxyButton()
        aiButton.bezelStyle = .texturedRounded; aiButton.setButtonType(.pushOnPushOff)
        aiButton.identifier = .init("toolbar.ai"); aiButton.setAccessibilityLabel("MCP 控制中心")
        aiButton.target = self; aiButton.action = #selector(toggleAIAssistant)
        aiButton.image = WorkspaceToolbarIcon.mcp.image; aiButton.imagePosition = .imageLeading
        aiButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
        refreshAIShortcut()
        updateButton.title = "更新"
        updateButton.identifier = .init("toolbar.checkUpdates")
        updateButton.target = self; updateButton.action = #selector(checkForUpdates)
        updateButton.image = WorkspaceToolbarIcon.update.image
        updateButton.imagePosition = .imageLeading; updateButton.bezelStyle = .texturedRounded
        sessionSidebarButton.title = ""; sessionSidebarButton.image = WorkspaceToolbarIcon.sidebar.image
        sessionSidebarButton.imagePosition = .imageOnly
        sessionSidebarButton.bezelStyle = .texturedRounded; sessionSidebarButton.setButtonType(.pushOnPushOff)
        sessionSidebarButton.target = self; sessionSidebarButton.action = #selector(toggleSessionSidebar)
        sessionSidebarButton.identifier = .init("toolbar.sessionSidebar"); sessionSidebarButton.setAccessibilityLabel("显示 / 隐藏会话列表")
        sessionSidebarButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
        let toolbar = WorkspaceToolbar(views: [sessionSidebarButton, connect, quickButton, new, local, files, AppUI.separator(), splitButton, tabGroupButton, arrangementButton, splitArrangementButton, AppUI.separator(), find, recordButton, tools, aiButton, syncIndicator, stopSyncButton, NSView(), sessionPropertiesControl, globalProxyButton, syncStatusButton, updateButton, settings])
        for case let button as NSButton in toolbar.arrangedSubviews {
            button.font = .systemFont(ofSize: 12); button.imageScaling = .scaleProportionallyDown
            button.bezelStyle = .recessed
            // Border-only-on-hover also hides a native popup's arrow. Keep
            // popups and the state-badged proxy toggle borderless for uniform chrome.
            let borderless = button is NSPopUpButton || button === globalProxyButton
            button.isBordered = !borderless
            button.showsBorderOnlyWhileMouseInside = !borderless
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        }
        topToolbar = toolbar
        toolbar.identifier = .init("workspace.toolbar")
        toolbar.compactButtons = [connect, new, local, files, updateButton, find, recordButton]
        for (button, label) in [(new, "新建会话"), (local, "本地终端"), (find, "搜索终端"), (recordButton, "记录终端日志")] {
            button.toolTip = label; button.setAccessibilityLabel(label)
        }
        toolbar.orientation = .horizontal; toolbar.spacing = 8
        toolbar.detachesHiddenViews = true
        toolbar.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        let toolbarHost = WorkspaceToolbarHost(toolbar)
        let workspace = wrapWithFileManager(wrapWithAI(wrapWithSessionSidebar(makeWorkspace())))
        syncIndicator.textColor = .systemOrange; syncIndicator.font = .systemFont(ofSize: 11, weight: .semibold)
        stopSyncButton.title = ""; stopSyncButton.imagePosition = .imageOnly; stopSyncButton.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "停止同步输入"); stopSyncButton.isBordered = false; stopSyncButton.contentTintColor = .systemOrange; stopSyncButton.toolTip = "停止同步输入"; stopSyncButton.setAccessibilityLabel("停止同步输入"); stopSyncButton.target = self; stopSyncButton.action = #selector(stopSyncInput)
        syncIndicator.isHidden = true; stopSyncButton.isHidden = true
        syncIndicator.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stopSyncButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
        let divider = ThemedDividerView(); divider.heightAnchor.constraint(equalToConstant: 1).isActive = true; topDivider = divider
        configureSessionLinkBar()
        sessionLinkHeight = sessionLinkBar.heightAnchor.constraint(equalToConstant: configuration.sessionLinks.visible ? WorkspaceVisualThemePreferences.current.linkBarHeight : 0)
        configureMasterWarning()
        let modernHeader = ModernHeaderToolbarView(workspace: self)
        modernHeaderBar = modernHeader
        toolbarSurface.clipsToBounds = true
        [toolbarSurface, toolbarHost, modernHeader, masterWarning, sessionLinkBar, workspace, divider].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; content.addSubview($0) }
        normalWorkspaceTop = workspace.topAnchor.constraint(equalTo: divider.bottomAnchor)
        focusWorkspaceTop = workspace.topAnchor.constraint(equalTo: content.topAnchor)
        NSLayoutConstraint.activate([
            toolbarSurface.topAnchor.constraint(equalTo: toolbarHost.topAnchor), toolbarSurface.leadingAnchor.constraint(equalTo: toolbarHost.leadingAnchor),
            toolbarSurface.trailingAnchor.constraint(equalTo: toolbarHost.trailingAnchor), toolbarSurface.bottomAnchor.constraint(equalTo: toolbarHost.bottomAnchor),
            modernHeader.topAnchor.constraint(equalTo: toolbarHost.topAnchor), modernHeader.leadingAnchor.constraint(equalTo: toolbarHost.leadingAnchor),
            modernHeader.trailingAnchor.constraint(equalTo: toolbarHost.trailingAnchor), modernHeader.bottomAnchor.constraint(equalTo: toolbarHost.bottomAnchor),
            toolbarHost.topAnchor.constraint(equalTo: content.topAnchor), toolbarHost.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            toolbarHost.trailingAnchor.constraint(equalTo: content.trailingAnchor), toolbarHost.heightConstraint,
            masterWarning.topAnchor.constraint(equalTo: toolbarHost.bottomAnchor), masterWarning.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            masterWarning.trailingAnchor.constraint(equalTo: content.trailingAnchor), masterWarningHeight,
            sessionLinkBar.topAnchor.constraint(equalTo: masterWarning.bottomAnchor), sessionLinkBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sessionLinkBar.trailingAnchor.constraint(equalTo: content.trailingAnchor), sessionLinkHeight,
            divider.topAnchor.constraint(equalTo: sessionLinkBar.bottomAnchor), divider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            normalWorkspaceTop!, workspace.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            workspace.trailingAnchor.constraint(equalTo: content.trailingAnchor), workspace.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
    }
    func clearTabStripDragPreviews() {
        tabStrip.clearDragPreview(); groupStrips.forEach { $0.1.clearDragPreview() }
    }
    func configureTerminalTabStrip(_ strip: TabStripView, groupID: UUID? = nil) {
        strip.allowsTabDragging = true
        strip.canAcceptTab = { [weak self] id in self?.isSecurityUnlocked == true && self?.tabs.contains(where: { $0.id == id }) == true }
        strip.onReorderTab = { [weak self] id, before in self?.reorderTab(id, before: before) ?? false }
        strip.canAcceptExternalTab = { [weak self] id, source in
            self?.externalTabSource(id, window: source, groupID: groupID) != nil
        }
        strip.onExternalTabDrop = { [weak self] id, sourceWindow, before in
            guard let self, let source = self.externalTabSource(id, window: sourceWindow, groupID: groupID),
                  let tab = source.tabs.first(where: { $0.id == id }) else { return false }
            return source.move(tab, to: self, before: before, inGroup: groupID)
        }
        strip.onDragOver = { [weak self] in self?.terminalHost.clearPreview(); self?.windowDropHost.clearPreview() }
        strip.onDragEnd = { [weak self] in
            self?.terminalHost.clearPreview(); self?.windowDropHost.clearPreview(); self?.tabStrip.clearDragPreview()
            self?.groupStrips.forEach { $0.1.clearDragPreview() }
        }
        strip.onDragCompletion = { [weak self] id, point, operation, cancelled in
            self?.finishTabDrag(id, at: point, operation: operation, cancelled: cancelled) != nil
        }
        strip.onSelect = { [weak self] id in
            guard let self, let tab = self.tabs.first(where: { $0.id == id }) else { return }
            self.select(tab)
        }
        strip.onClose = { [weak self] id in
            guard let self, let tab = self.tabs.first(where: { $0.id == id }) else { return }
            self.close(tab)
        }
        strip.onDuplicate = { [weak self] id in
            guard let self, let tab = self.tabs.first(where: { $0.id == id }) else { return }
            self.duplicateTab(tab)
        }
        strip.contextMenu = { [weak self] in self?.sessionTabContextMenu($0) }
        strip.backgroundMenu = { [weak self] in self?.tabBarContextMenu() }
        strip.setAddDescription("新建空白标签页")
        strip.onAdd = { [weak self] in self?.newBlankTab() }
    }
    private func buildLocalTerminalInterface() {
        window?.titlebarSeparatorStyle = .none
        applyLocalTerminalChrome()
        tabStrip.allowsTabDragging = true
        tabStrip.canAcceptTab = { [weak self] id in self?.tabs.contains(where: { $0.id == id }) == true }
        tabStrip.onReorderTab = { [weak self] id, before in self?.reorderTab(id, before: before) ?? false }
        tabStrip.onDragEnd = { [weak self] in self?.tabStrip.clearDragPreview() }
        tabStrip.onAdd = { [weak self] in self?.newLocal() }
        tabStrip.onSelect = { [weak self] id in
            guard let self, let tab = tabs.first(where: { $0.id == id }) else { return }
            select(tab)
        }
        tabStrip.onClose = { [weak self] id in
            guard let self, let tab = tabs.first(where: { $0.id == id }) else { return }
            close(tab)
        }
        tabStrip.onDuplicate = { [weak self] id in
            guard let self, let tab = self.tabs.first(where: { $0.id == id }) else { return }
            self.duplicateLocalTerminalTab(tab)
        }
        tabStrip.contextMenu = { [weak self] id in self?.localTerminalTabContextMenu(id) }
        for view in [tabStrip, terminalHost] {
            view.translatesAutoresizingMaskIntoConstraints = false
            windowDropHost.addSubview(view)
        }
        tabStripHeight = tabStrip.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            tabStripHeight, tabStrip.topAnchor.constraint(equalTo: windowDropHost.topAnchor),
            tabStrip.leadingAnchor.constraint(equalTo: windowDropHost.leadingAnchor),
            tabStrip.trailingAnchor.constraint(equalTo: windowDropHost.trailingAnchor),
            terminalHost.topAnchor.constraint(equalTo: tabStrip.bottomAnchor),
            terminalHost.leadingAnchor.constraint(equalTo: windowDropHost.leadingAnchor),
            terminalHost.trailingAnchor.constraint(equalTo: windowDropHost.trailingAnchor),
            terminalHost.bottomAnchor.constraint(equalTo: windowDropHost.bottomAnchor)
        ])
    }
    var localTerminalAppearance: NSAppearance? {
        guard isLocalTerminalWindow else { return nil }
        return NSAppearance(named: configuration.preferences.colorScheme.isDark ? .darkAqua : .aqua)
    }

    func applyLocalTerminalChrome() {
        guard let appearance = localTerminalAppearance,
              let background = NSColor(hex: configuration.preferences.colorScheme.background) else { return }
        window?.appearance = appearance
        window?.backgroundColor = background
        tabStrip.surfaceColor = background
    }

    private func makeWorkspace() -> NSView {
        let workspace = NSView()
        configureTerminalTabStrip(tabStrip)
        configureExternalTabDrop(on: terminalHost)
        terminalHost.target = { [weak self] source, point in self?.tabDropTarget(source: source, point: point) }
        terminalHost.drop = { [weak self] source, target in
            if target.position == .newWindow { return self?.detachTab(source) != nil }
            if let group = target.group { return self?.moveTab(source, toGroup: group) ?? false }
            if let tab = target.tab { return self?.moveTab(source, beside: tab, position: target.position) ?? false }
            return false
        }
        tabStripHeight = tabStrip.heightAnchor.constraint(equalToConstant: TabStripView.barHeight)
        composerHeight = composerHost.heightAnchor.constraint(equalToConstant: 0)
        quickSendHeight = quickSendBar.heightAnchor.constraint(equalToConstant: configuration.preferences.quickSendBarVisible ? WorkspaceVisualThemePreferences.current.quickSendHeight : 0)
        quickSendBar.isHidden = !configuration.preferences.quickSendBarVisible
        quickSendBar.onScope = { [weak self] in self?.chooseQuickSendScope($0) }
        quickSendBar.onSend = { [weak self] in self?.sendQuickCommand($0) ?? false }
        quickSendBar.onMultiline = { [weak self] in self?.composeQuickCommand($0) }
        quickSendBar.onManage = { [weak self] in self?.showQuickCommands() }
        quickSendBar.onEscape = { [weak self] in self?.selectedTab?.activePane.activate() }
        [tabStrip, terminalHost, composerHost, quickSendBar].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; workspace.addSubview($0) }
        NSLayoutConstraint.activate([
            tabStrip.topAnchor.constraint(equalTo: workspace.topAnchor), tabStrip.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            tabStrip.trailingAnchor.constraint(equalTo: workspace.trailingAnchor), tabStripHeight,
            terminalHost.topAnchor.constraint(equalTo: tabStrip.bottomAnchor), terminalHost.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            terminalHost.trailingAnchor.constraint(equalTo: workspace.trailingAnchor), terminalHost.bottomAnchor.constraint(equalTo: composerHost.topAnchor),
            composerHost.leadingAnchor.constraint(equalTo: workspace.leadingAnchor), composerHost.trailingAnchor.constraint(equalTo: workspace.trailingAnchor), composerHost.bottomAnchor.constraint(equalTo: quickSendBar.topAnchor), composerHeight,
            quickSendBar.leadingAnchor.constraint(equalTo: workspace.leadingAnchor), quickSendBar.trailingAnchor.constraint(equalTo: workspace.trailingAnchor), quickSendBar.bottomAnchor.constraint(equalTo: workspace.bottomAnchor), quickSendHeight
        ])
        // One decoration per workspace window, independent of tab and split views.
        clockView.translatesAutoresizingMaskIntoConstraints = false
        clockView.identifier = .init("workspace.clock")
        workspace.addSubview(clockView); clockView.constrain(to: terminalHost)
        clockView.apply(configuration.preferences)
        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.identifier = .init("welcome.brandIcon")
        icon.setAccessibilityLabel("OShell 应用图标")
        welcomeBrandIcon = icon
        icon.widthAnchor.constraint(equalToConstant: 68).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 68).isActive = true
        let title = NSTextField(labelWithString: "OShell"); title.font = .systemFont(ofSize: 26, weight: .bold)
        let subtitle = NSTextField(labelWithString: "连接你的服务器，专注每一条命令。")
        subtitle.textColor = .secondaryLabelColor; subtitle.font = .systemFont(ofSize: 13.5)
        let buttons = AppUI.row([
            AppUI.button("新建 SSH 会话", primary: true) { [weak self] in self?.newSession() },
            AppUI.button("打开本地终端", symbol: "terminal") { [weak self] in self?.newLocal() }
        ]); buttons.spacing = 12
        welcomeLaunchpad.onOpenProfile = { [weak self] id in
            guard let self, self.isSecurityUnlocked, let profile = self.configuration.profiles.first(where: { $0.id == id }) else { return }
            self.open(profile)
        }
        welcomeLaunchpad.onQuickSwitch = { [weak self] in self?.showQuickSessionSwitcher() }
        let shortcuts = NSTextField(labelWithString: "工具栏可新建终端、排列多个会话和搜索；快捷键可在设置中自定义。")
        shortcuts.font = .systemFont(ofSize: 11); shortcuts.textColor = .tertiaryLabelColor
        let center = NSStackView(views: [icon, title, subtitle, buttons, welcomeLaunchpad, shortcuts])
        center.orientation = .vertical; center.spacing = 16; center.alignment = .centerX
        center.detachesHiddenViews = true
        center.setCustomSpacing(6, after: icon); center.setCustomSpacing(8, after: title)
        center.translatesAutoresizingMaskIntoConstraints = false; welcome.addSubview(center)
        welcome.onResize = { [weak self] in self?.updateWelcomeLaunchpadVisibility() }
        NSLayoutConstraint.activate([
            center.centerXAnchor.constraint(equalTo: welcome.centerXAnchor),
            center.centerYAnchor.constraint(equalTo: welcome.centerYAnchor, constant: -6)
        ])
        refreshWelcomeLaunchpad()
        showWelcome()
        return workspace
    }
    private func install(_ view: NSView) {
        if let responder = window?.firstResponder as? OShellTerminal, responder.isDescendant(of: terminalHost) {
            window?.makeFirstResponder(nil)
        }
        terminalHost.subviews.forEach { $0.removeFromSuperview() }
        // NSSplitView disables autoresizing-mask constraints on its children.
        // A promoted child is now frame-managed by the host; leaving this off
        // lets its internal constraints shrink it to just the header row.
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = terminalHost.bounds; view.autoresizingMask = [.width, .height]; terminalHost.addSubview(view)
    }
    private func showWelcome() { refreshWelcomeLaunchpad(); install(welcome) }
    func refreshWelcomeLaunchpad() {
        welcomeLaunchpad.update(configuration: configuration, unlocked: isSecurityUnlocked)
        updateWelcomeLaunchpadVisibility()
    }
    func updateWelcomeLaunchpadVisibility() {
        let size = welcome.bounds.size
        let width = size.width > 0 ? size.width : ((window?.contentView?.bounds.width ?? 960) - (sidebarWidth?.constant ?? 0))
        let height = size.height > 0 ? size.height : ((window?.contentView?.bounds.height ?? 700) - 106)
        welcomeLaunchpad.maxWidthConstraint.constant = min(440, max(240, width - 40))
        let shouldHide = !welcomeLaunchpad.hasEntries || width < 300 || height < 448
        if welcomeLaunchpad.isHidden != shouldHide {
            welcomeLaunchpad.isHidden = shouldHide
        }
        welcome.needsLayout = true
    }
    private var selectedProfile: SessionProfile? { sessionManager?.selectedProfile }
    var requiresSharingProtection: Bool {
        store.requiresMasterProtection || windowCoordinator?.webDAV.syncEnabled == true || (ProcessInfo.processInfo.environment["OSHELL_DATA_DIR"] == nil && (try? StorageLocation().pending()) != nil)
    }
    var knownHostsURL: URL {
        SSHHostTrustStore.resolve(
            storeURL: store.url,
            requiresMasterProtection: store.requiresMasterProtection,
            localStateDirectory: StorageLocation.localStateDirectory,
            hostTrustRoot: WebDAVSync.root.appendingPathComponent("host-trust", isDirectory: true)
        )
    }
    @discardableResult func saveConfiguration(_ value: Configuration, updatingMasterProtection: Bool = false, storageMaster: String? = nil, targetEdit: ConfigurationStore.TargetEdit? = nil, modeUpdates: [UUID: SSHSessionMode] = [:]) -> Bool {
        guard !isLocalTerminalWindow || isSecurityUnlocked else { return false }
        guard !loadFailed else { Dialogs.message("原配置读取失败，本次启动不会覆盖配置。"); return false }
        guard !SharedConflictDrafts.exists(for: store) else { Dialogs.message("还有未处理的本机同步草稿，请先选择“会话 → 处理同步冲突…”。"); return false }
        if store.encryptedStorage && store.masterPassword == nil {
            guard let master = PasswordVault.shared.masterForImport(hasSavedPasswords: true) else { return false }
            store.masterPassword = master
        }
        let oldStorageMaster = store.masterPassword, oldEncryption = store.encryptedStorage
        var committed = false
        defer { if !committed { store.masterPassword = oldStorageMaster; store.encryptedStorage = oldEncryption } }
        do {
            if updatingMasterProtection {
                if value.masterPasswordVerifier == nil && !requiresSharingProtection { store.masterPassword = nil; store.encryptedStorage = false }
                else if store.requiresMasterProtection || oldStorageMaster != nil { store.masterPassword = storageMaster ?? oldStorageMaster }
            }
            var normalized = PasswordVault.shared.currentCredentials(in: value)
            var migrated: CredentialRotation?
            if !updatingMasterProtection {
                normalized.masterPasswordVerifier = configuration.masterPasswordVerifier
                if normalized.masterPasswordVerifier == nil,
                   normalized.hasMasterPassword || configuration.hasMasterPassword {
                    guard let master = PasswordVault.shared.cachedMaster else { throw ModelError.invalid("请先解锁主密码再保存配置。") }
                    let protected = configuration.hasMasterPassword ? configuration : normalized
                    try MasterPasswordProtection.verifyStartup(protected, password: master)
                    migrated = try MasterPasswordProtection.enabling(normalized, password: master, credentialKey: { try PasswordVault.shared.migrationKey($0, master: master) })
                    normalized = migrated!.configuration
                }
            }
            try normalized.migrateFileSessions()
            try normalized.migrateProxyCatalog()
            try normalized.sessionDefaults.validate()
            normalized.sessionLinks.normalize(profiles: normalized.profiles)
            normalized.normalizeSessionLinkDirectories()
            if requiresSharingProtection { try SharingProtection.require(normalized) }
            var mergedSharedChanges = false
            do { try store.save(normalized, targetEdit: targetEdit, modeUpdates: modeUpdates) }
            catch let conflict as SharedConfigurationConflict {
                guard targetEdit == nil, modeUpdates.isEmpty else { throw ModelError.invalid("配置或目标密码已改变，请重新打开会话属性。") }
                guard !updatingMasterProtection, migrated == nil else { throw ModelError.invalid("共享配置已变化，请重新载入后再修改主密码。") }
                guard let resolved = try resolveSharedDraft(.init(base: conflict.base, local: normalized)) else { return false }
                normalized = resolved; mergedSharedChanges = true
                PasswordVault.shared.acceptSharedConfiguration(normalized)
            }
            if let migrated, let master = PasswordVault.shared.cachedMaster { PasswordVault.shared.acceptRotation(migrated, master: master) }
            acceptSavedConfiguration(normalized, applyPreferences: mergedSharedChanges)
            committed = true
            return true
        } catch { Dialogs.message("保存配置失败：\(error.localizedDescription)"); return false }
    }
    func acceptSavedConfiguration(_ value: Configuration, applyPreferences: Bool = false) {
        PasswordVault.shared.configureProtection(value)
        receiveConfiguration(value)
        ShortcutRuntime.install(value.preferences.keyboardShortcuts)
        windowCoordinator?.publish(value, from: self)
        if applyPreferences {
            ApplicationAppearance.apply(value.preferences.interfaceTheme)
            try? appUpdater.configure()
        }
    }
    private func persist() { _ = saveConfiguration(configuration) }
    @objc func showSessionManager() {
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        if sessionManager == nil { sessionManager = SessionManager(workspace: self) }
        sessionManager?.show()
    }
    func showSessionDirectory(_ directory: String) {
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        showSessionManager()
        sessionManager?.kindFilter.selectItem(at: 0)
        sessionManager?.revealDirectory(directory)
    }
    func showSessionManagerSelection(_ profile: SessionProfile) {
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        showSessionManager(); sessionManager?.reveal(profile)
    }
    func showSessionManagerLink(_ id: UUID) {
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        showSessionManager(); sessionManager?.revealLink(id)
    }
    func showFileSessions(selection: @escaping (SessionProfile) -> Void) {
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        if sessionManager == nil { sessionManager = SessionManager(workspace: self) }
        sessionManager?.showFiles(selection: selection)
    }
    @objc func importSessions() {
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        showSessionManager(); sessionManager?.importSessions()
    }
    @objc func exportSessions() {
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        showSessionManager(); sessionManager?.exportAll()
    }
    @objc func newSession() { createSession(kind: .ssh) }
    func createSession(kind: SessionKind, initialSSHMode: SSHSessionMode = .terminal, directory: String? = nil, showManager: Bool = true) {
        PopupPresentation.performTopLevelModal(over: window) {
            var sshMode: SSHSessionMode?
            var targetChange: TargetPasswordChange?
            var titleChoice: (UUID, SessionTitleDisplayMode)?
            guard let profile = Dialogs.session(profiles: credentialProfiles, directories: SessionDirectory.all(configuration), initialDirectory: directory ?? sessionManager?.currentDirectory ?? "服务器", kind: kind, defaults: configuration.sessionDefaults, proxies: configuration.proxies, manageProxies: manageProxiesForEditor, localMode: initialSSHMode, localSelection: { sshMode = $0; targetChange = $1 }, titleSelection: { titleChoice = ($0, $1) }) else { return }
            var value = configuration; value.profiles.append(profile)
            if saveConfiguration(value, targetEdit: targetChange.map { .init(id: profile.id, expectedRevision: nil, change: $0) }, modeUpdates: sshMode.map { [profile.id: $0] } ?? [:]) {
                saveSessionTitleChoice(titleChoice)
                if showManager {
                    if sessionManager == nil { sessionManager = SessionManager(workspace: self) }
                    sessionManager?.reveal(profile); sessionManager?.showPreservingMode()
                }
            }
        }
    }
    @objc func editSession() { if let profile = selectedProfile { editSavedSession(profileID: profile.id) } }
    func editSavedSession(profileID: UUID, preserveManagerDirectory: Bool = false) {
        PopupPresentation.performTopLevelModal(over: window) {
            var sshMode: SSHSessionMode?
            var targetChange: TargetPasswordChange?
            var titleChoice: (UUID, SessionTitleDisplayMode)?
            let revision: UUID?
            do { revision = try store.targetRevision(profileID) } catch { Dialogs.message(error.localizedDescription); return }
            guard isSecurityUnlocked, let selected = configuration.profiles.first(where: { $0.id == profileID }), selected.kind != .local else { return }
            let openingMode = store.sshMode(for: selected)
            guard let profile = Dialogs.session(selected, profiles: credentialProfiles, directories: SessionDirectory.all(configuration), defaults: configuration.sessionDefaults, proxies: configuration.proxies, manageProxies: manageProxiesForEditor, localMode: openingMode, localSelection: { sshMode = $0; targetChange = $1 }, titleSelection: { titleChoice = ($0, $1) }),
                  let index = configuration.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
            guard configuration.profiles[index] == selected, store.sshMode(for: selected) == openingMode, (try? store.targetRevision(profileID)) == revision else {
                Dialogs.message("会话或目标密码已在其他窗口修改，请重新打开会话属性。"); return
            }
            var value = configuration; value.profiles[index] = profile
            let linkID = sessionManager?.selectedLink?.id
            if saveConfiguration(value, targetEdit: targetChange.map { .init(id: profile.id, expectedRevision: revision, change: $0) }, modeUpdates: sshMode.map { [profile.id: $0] } ?? [:]) {
                saveSessionTitleChoice(titleChoice)
                if !preserveManagerDirectory {
                    if let linkID { sessionManager?.revealLink(linkID) } else { sessionManager?.reveal(profile) }
                } else if let linkID {
                    sessionManager?.revealLink(linkID)
                }
            }
        }
    }
    @objc func deleteSession() { if let profile = selectedProfile { deleteSavedSession(profileID: profile.id) } }
    func deleteSavedSession(profileID: UUID) {
        PopupPresentation.performTopLevelModal(over: window) {
            guard isSecurityUnlocked, let profile = configuration.profiles.first(where: { $0.id == profileID }), Dialogs.confirm("删除“\(profile.name)”？", text: "已打开的连接继续保留。", action: "删除") else { return }
            var value = configuration; value.profiles.removeAll { $0.id == profile.id }; _ = saveConfiguration(value)
        }
    }
    @objc func connectSelected() { if let profile = selectedProfile { open(profile) } else { showSessionManager() } }
    @objc private func connectQuick(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let profile = configuration.profiles.first(where: { $0.id == id }) else { return }; open(profile)
    }
    func buildQuickConnectMenu(includePullDownTitle: Bool) -> NSMenu {
        let catalog = SessionCatalogPresentation.visibleConfiguration(configuration)
        let profilesByID = Dictionary(uniqueKeysWithValues: catalog.profiles.map { ($0.id, $0) })
        // Explicit references are quick connections even when the source profile
        // is not starred. Resolve the original profile without copying its identity.
        let entries: [(profile: SessionProfile, title: String, directory: String, shortcut: Bool)] =
            catalog.profiles.filter(\.quickConnect).map { ($0, $0.name, $0.group, false) }
            + catalog.sessionLinks.entries.compactMap { link in
                guard let profile = profilesByID[link.profileID] else { return nil }
                return (profile, link.name, SessionLinks.directory(for: link.folder), true)
            }
        let directories = SessionDirectory.all(catalog)
        let globalProxy = Result { try GlobalProxySettings.load() }
        let visibleIDs = Set(entries.map { $0.profile.id })
        let connectionDetails = Dictionary(uniqueKeysWithValues: catalog.profiles.filter { visibleIDs.contains($0.id) }.map {
            ($0.id, QuickConnectDetails.connection($0, configuration: configuration, globalProxy: globalProxy))
        })
        func populate(_ menu: NSMenu, directory: String) {
            for child in directories where SessionDirectory.parent(child) == directory && entries.contains(where: { SessionDirectory.contains($0.directory, in: child) }) {
                let item = NSMenuItem(title: String(child.split(separator: "/").last!), action: nil, keyEquivalent: "")
                item.image = (child == SessionLinks.rootDirectory ? SessionListIcon.linksDirectory : .directory).menuImage()
                let submenu = NSMenu(); item.submenu = submenu; menu.addItem(item); populate(submenu, directory: child)
            }
            for entry in entries.filter({ $0.directory == directory }).sorted(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
                let item = NSMenuItem(title: entry.title, action: #selector(connectQuick(_:)), keyEquivalent: "")
                item.image = SessionListIcon.session(entry.profile.kind, shortcut: entry.shortcut).menuImage()
                let details = QuickConnectDetails.text(profile: entry.profile, title: entry.title, directory: entry.directory,
                                                       shortcut: entry.shortcut, connection: connectionDetails[entry.profile.id] ?? "")
                item.target = self; item.representedObject = entry.profile.id; item.toolTip = details
                let row = QuickConnectMenuRow(title: entry.title, image: item.image!, details: details)
                row.canCopy = { [weak self] in self?.isSecurityUnlocked == true }
                item.view = row; menu.addItem(item)
            }
        }
        let menu = NSMenu()
        if includePullDownTitle {
            menu.addItem(withTitle: "快捷连接", action: nil, keyEquivalent: "").image = WorkspaceToolbarIcon.quickConnect.image
        }
        let switcher = NSMenuItem(title: "快速切换 / 连接会话…", action: #selector(showQuickSessionSwitcher), keyEquivalent: "")
        switcher.target = self
        menu.addItem(switcher)
        let beforeCount = menu.items.count
        populate(menu, directory: "")
        if menu.items.count == beforeCount {
            let item = menu.addItem(withTitle: "暂无快捷会话", action: nil, keyEquivalent: "")
            item.isEnabled = false
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "管理会话…", action: #selector(showSessionManager), keyEquivalent: "").target = self
        return menu
    }
    private func rebuildQuickLinks() {
        if isLocalTerminalWindow { quickMenu?.removeAllItems(); return }
        rebuildSessionLinkBar()
        quickButton.menu = buildQuickConnectMenu(includePullDownTitle: true)
        if let quickMenu {
            quickMenu.removeAllItems()
            let built = buildQuickConnectMenu(includePullDownTitle: false)
            // Main bar "快捷连接" menu skips the first switcher row so it matches its classic items
            for item in built.items.dropFirst() where item.title != "暂无快捷会话" {
                built.removeItem(item)
                quickMenu.addItem(item)
            }
        }
        modernHeaderBar?.refresh()
    }
    func duplicateTab(_ tab: TerminalTab) {
        guard isSecurityUnlocked, tabs.contains(where: { $0 === tab }), tab.activePane.canDuplicateConnection else { return }
        guard let pane = replica(of: tab.activePane) else { return }
        insertCopy(pane, after: tab)
    }
    func duplicateLocalTerminalTab(_ tab: TerminalTab) {
        guard canUseTerminalWindow, tabs.contains(where: { $0 === tab }) else { return }
        let profile = configuration.profiles.first { $0.kind == .local } ?? .local
        let pane = makePane(profile)
        pane.localStartDirectory = tab.activePane.localShellDirectory
        let settings = (try? SessionTitleSettings.load()) ?? .init()
        if settings.overrides[profile.id.uuidString.lowercased()] == nil {
            pane.applyTitleDisplayMode(tab.activePane.titleDisplayMode)
        }
        insertCopy(pane, after: tab)
    }
    @objc private func duplicateLocalTabFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }) else { return }
        duplicateLocalTerminalTab(tab)
    }
    @objc private func closeOtherLocalTabsFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let keep = tabs.first(where: { $0.id == id }) else { return }
        let others = tabs.filter { $0.id != id }
        guard !others.isEmpty else { return }
        if others.contains(where: { $0.layout.panes.contains(where: \.hasActiveProcess) }),
           !Dialogs.confirmTabClose("关闭其他 \(others.count) 个标签？", text: "其他标签中的本地终端进程会结束，当前标签保持运行。") { return }
        for other in others {
            other.layout.panes.forEach { $0.shutdown() }
            other.displayView.removeFromSuperview()
            tabHistory.removeAll { $0 == other.id }
        }
        tabs = [keep]
        selectedTab = keep
        rebuildWorkspace()
        select(keep)
        scheduleIdleMemoryReclaim()
    }
    func localTerminalTabContextMenu(_ id: UUID) -> NSMenu? {
        guard tabs.contains(where: { $0.id == id }) else { return nil }
        let menu = NSMenu(); menu.autoenablesItems = false
        let add = menu.addItem(withTitle: "新建标签", action: #selector(newLocal), keyEquivalent: "")
        add.target = self
        let dup = menu.addItem(withTitle: "复制标签", action: #selector(duplicateLocalTabFromMenu(_:)), keyEquivalent: "")
        dup.target = self; dup.representedObject = id
        menu.addItem(.separator())
        let closeOthers = menu.addItem(withTitle: "关闭其他标签", action: #selector(closeOtherLocalTabsFromMenu(_:)), keyEquivalent: "")
        closeOthers.target = self; closeOthers.representedObject = id; closeOthers.isEnabled = tabs.count > 1
        let closeOne = menu.addItem(withTitle: "关闭标签", action: #selector(closeTabFromMenu(_:)), keyEquivalent: "")
        closeOne.target = self; closeOne.representedObject = id
        return menu
    }
    private func insertCopy(_ pane: TerminalPane, after source: TerminalTab) {
        guard let index = tabs.firstIndex(where: { $0 === source }) else { return }
        let duplicate = TerminalTab(pane)
        tabs.insert(duplicate, at: index + 1)
        if let group = customTabLayout?.group(containing: source.id), let position = group.tabs.firstIndex(of: source.id) {
            group.tabs.insert(duplicate.id, at: position + 1)
            activeTabGroupID = group.id
        }
        selectedTab = duplicate
        rebuildWorkspace(); select(duplicate)
    }
    /// 复制或重连标签时解析应继承的完整会话属性：
    /// - 对外部唤起的复用连接，严格维持原连接身份和会话属性以匹配既有复用通道；
    /// - 对已保存会话的新连接复制/重连，优先继承当前配置中最新保存的完整属性（代理、隧道、认证方式、保活、私钥、密码等），
    ///   若源标签存在未持久化的实时空闲保活修改，则叠加保留该实时空闲配置；
    /// - 对仅复用已有 SSH 通道的克隆标签，在连接目标未变时同步最新名称、标题方式与空闲保活设置。
    func inheritedProfile(for source: TerminalPane, reuseConnection: Bool) -> SessionProfile {
        if reuseConnection, source.sshConnectionGroup?.isExternal == true {
            return source.profile
        }
        guard !source.isBlank else { return source.profile }
        if let saved = configuration.profiles.first(where: { $0.id == source.profile.id && $0.kind == source.profile.kind }) {
            if reuseConnection {
                var next = source.profile
                if saved.host == next.host && saved.port == next.port && saved.username == next.username {
                    next.name = saved.name
                    next.group = saved.group
                    next.initialDirectory = saved.initialDirectory
                    next.quickConnect = saved.quickConnect
                    next.titleMode = saved.titleMode
                    if !source.hasLiveKeepAliveOverride,
                       let mergedKeepAlive = try? next.keepAlive.replacingIdle(with: saved.keepAlive) {
                        next.keepAlive = mergedKeepAlive
                    }
                }
                return next
            }
            var next = saved
            next.runtimeProxyRoute = []
            next.runtimeSSHMode = nil
            if source.hasLiveKeepAliveOverride,
               let mergedKeepAlive = try? next.keepAlive.replacingIdle(with: source.profile.keepAlive) {
                next.keepAlive = mergedKeepAlive
            }
            return next
        }
        var next = source.profile
        if !reuseConnection { next.runtimeProxyRoute = [] }
        return next
    }
    private func makeReplicatedPane(from source: TerminalPane, connectionGroup: SSHConnectionGroup? = nil, reuseConnection: Bool = false) -> TerminalPane {
        let profile = inheritedProfile(for: source, reuseConnection: reuseConnection)
        let pane = makePane(profile, terminalType: source.externalTerminalType, connectionGroup: connectionGroup, reuseConnection: reuseConnection, blank: source.isBlank)
        if source.profile.kind == .local && !source.isBlank {
            pane.localStartDirectory = source.localShellDirectory
        }
        if !source.isBlank {
            let settings = (try? SessionTitleSettings.load()) ?? .init()
            if settings.overrides[profile.id.uuidString.lowercased()] == nil {
                pane.applyTitleDisplayMode(source.titleDisplayMode)
            }
        }
        if source.hasLiveKeepAliveOverride {
            pane.markLiveKeepAliveInherited()
        }
        return pane
    }
    private func replica(of source: TerminalPane) -> TerminalPane? {
        let group = source.sshConnectionGroup?.isExternal == true ? source.sshConnectionGroup : nil
        if let group, !group.isAvailable {
            Dialogs.message(group.isAuthenticated ? "已认证的堡垒机连接已失效，请从 USM 重新打开会话。" : "堡垒机会话尚未完成认证，请登录完成后再新建标签。")
            return nil
        }
        return makeReplicatedPane(from: source, connectionGroup: group, reuseConnection: group != nil)
    }
    @objc func newBlankTab() {
        guard isSecurityUnlocked else { return }
        let tab = TerminalTab(makePane(.local, blank: true)); tabs.append(tab); selectedTab = tab
        rebuildWorkspace(); select(tab)
    }
    func canCopySSHChannel(_ tab: TerminalTab) -> Bool {
        let pane = tab.activePane
        return pane.profile.kind == .ssh && !pane.ended && !pane.isShutdown && pane.sessionReady && pane.sshConnectionGroup?.isAvailable == true
    }
    @objc func copyTabSession(_ sender: NSMenuItem) {
        guard isSecurityUnlocked, let id = sender.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }) else { return }
        let pane = makeReplicatedPane(from: tab.activePane)
        insertCopy(pane, after: tab)
    }
    @objc func copyTabSSHChannel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }), canCopySSHChannel(tab) else { return }
        let source = tab.activePane
        let pane = makeReplicatedPane(from: source, connectionGroup: source.sshConnectionGroup, reuseConnection: true)
        insertCopy(pane, after: tab)
    }
    @objc func newBlankFromTab(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            activeTabGroupID = customTabLayout?.group(containing: id)?.id ?? customTabLayout?.groups.first(where: { $0.id == id })?.id
        }
        newBlankTab()
    }
    @objc func reconnectTabFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }) else { return }
        select(tab); reconnect()
    }
    @objc func closeTabFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }) else { return }
        close(tab)
    }
    @objc func splitPaneFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }) else { return }
        select(tab); split(vertical: sender.tag == 0)
    }
    @objc func newLocal() {
        guard canUseTerminalWindow else { return }
        let profile = configuration.profiles.first { $0.kind == .local } ?? .local
        let pane = makePane(profile)
        if isLocalTerminalWindow { pane.localStartDirectory = selectedTab?.activePane.localShellDirectory }
        presentConnection(pane, reusingIdlePane: !isLocalTerminalWindow)
    }
    func openLocalDirectories(_ directories: [URL]) {
        guard canUseTerminalWindow else { return }
        for directory in directories {
            let pane = makePane(configuration.profiles.first(where: { $0.kind == .local }) ?? .local)
            pane.localStartDirectory = directory
            presentConnection(pane, reusingIdlePane: false)
        }
        show(); NSApp.activate(ignoringOtherApps: true)
    }
    private func makePane(_ profile: SessionProfile, oneTimePassword: String? = nil, terminalType: String? = nil, connectionGroup: SSHConnectionGroup? = nil, reuseConnection: Bool = false, blank: Bool = false) -> TerminalPane {
        idleMemoryReclaimer.cancel()
        let knownHosts = profile.kind.usesSSH ? knownHostsURL : nil
        if let knownHosts { try? FileManager.default.createDirectory(at: knownHosts.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        var resolved = profile
        var preparationError: Error?
        if !reuseConnection {
            resolved.runtimeProxyRoute = []
            do { resolved = try resolvedConnectionProfile(resolved) } catch { preparationError = error }
        }
        let pane = TerminalPane(profile: resolved, preferences: configuration.preferences, knownHostsFile: knownHosts, oneTimePassword: oneTimePassword, terminalType: terminalType, connectionGroup: connectionGroup, reuseConnection: reuseConnection, blank: blank)
        pane.connectionPreparationError = preparationError
        if profile.kind == .local, !blank {
            let settings = (try? SessionTitleSettings.load()) ?? .init()
            pane.applyTitleDisplayMode(settings.overrides[profile.id.uuidString.lowercased()] ?? (configuration.profiles.contains { $0.id == profile.id } ? SessionTitleDisplayMode(profile.titleMode) : settings.defaultMode))
        }
        bindPane(pane)
        return pane
    }
    private func bindPane(_ pane: TerminalPane) {
        if let saved = configuration.profiles.first(where: { $0.id == pane.profile.id }) { pane.updateSessionTitleName(saved.name) }
        bindBastion(pane)
        let profile = pane.profile
        var wasSaved = configuration.profiles.contains { $0.id == profile.id }
        pane.credentialsForConnection = { [weak self] in
            var candidate = profile
            if let saved = self?.configuration.profiles.first(where: { $0.id == profile.id }) {
                wasSaved = true
                let sameUser = saved.username == profile.username || (profile.username.isEmpty && saved.username == (try? SSHIdentity.resolve(profile))?.user)
                if saved.host == profile.host && saved.port == profile.port && sameUser && saved.kind == profile.kind {
                    candidate.username = saved.username; candidate.encryptedPassword = saved.encryptedPassword
                }
            }
            return candidate
        }
        pane.onSaveAuthenticatedPassword = { [weak self] original, password, identity in
            self?.saveAuthenticatedPassword(password, profile: original, identity: identity, requireExisting: wasSaved) { if $0 { wasSaved = true } }
        }
        pane.onFocus = { [weak self] pane in
            guard let self, let tab = self.tabs.first(where: { $0.layout.panes.contains(where: { $0 === pane }) }) else { return }
            tab.activePane = pane
            if pane.terminal.window === self.window, pane.terminal.isDescendant(of: self.terminalHost), !pane.terminal.isHiddenOrHasHiddenAncestor {
                // This callback also runs inside AppKit's responder transition.
                // Never detach/rebuild views while becomeFirstResponder is active.
                let changedTab = self.selectedTab !== tab
                self.selectedTab = tab
                if let group = self.customTabLayout?.group(containing: tab.id) { group.active = tab.id; self.activeTabGroupID = group.id }
                self.refreshSelection()
                if changedTab {
                    self.tabStrip.revealSelection()
                    self.groupStrips.first { $0.0.tabs.contains(tab.id) }?.1.revealSelection()
                }
            } else { self.select(tab, focus: false) }
        }
        pane.onDisplayResourcesReleased = { [weak self] in self?.scheduleIdleMemoryReclaim() }
        pane.onState = { [weak self] in self?.refreshSelection() }
        pane.onOutput = { [weak self] pane in self?.recordTerminalOutput(pane) }
        pane.onCloseRequested = { [weak self] pane in
            self?.closeSessionPane(pane)
        }
        pane.onReconnectRequested = { [weak self] pane in self?.reconnectPane(pane) }
        pane.onUserInput = { [weak self] pane, bytes in self?.routeKeyboard(pane, bytes: bytes) ?? false }
        pane.onPaste = { [weak self] pane, text in self?.pasteText(text, from: pane) }
        pane.onPasteImage = { [weak self] pane, image in self?.pasteImage(image, from: pane) }
        if isLocalTerminalWindow {
            pane.onShellExit = { [weak self, weak pane] in
                if let pane { self?.closeSessionPane(pane) }
            }
        } else { pane.onAI = { [weak self] pane in self?.showAI(for: pane) } }
        pane.onFilesDropped = { [weak self] pane, urls in self?.openFiles(from: pane, uploading: urls) }
        pane.applyHighlights(configuration.highlightSets.first { $0.id == configuration.preferences.highlightSetID })
        pane.onError = { [weak self] message in
            PopupPresentation.enqueueTopLevelModal(over: self?.window) { Dialogs.message(message) }
        }
        pane.onHostKeyChange = { [weak self] pane, change in self?.confirmHostKeyChange(pane, change: change) }
    }
    /// Reuse only the selected idle leaf, keeping its tab identity and group.
    /// A tool launched from OShell > still owns the leaf until it exits.
    private func presentConnection(_ pane: TerminalPane, reusingIdlePane: Bool = true) {
        if reusingIdlePane, let tab = selectedTab, tabs.contains(where: { $0 === tab }),
           !tab.activePane.isShutdown, !tab.activePane.hasActiveProcess, !tab.activePane.isTransferring {
            let old = tab.activePane
            let wasZoomed = tab.restoreZoom()
            if wasZoomed { rebuildWorkspace() }
            old.shutdown()
            tab.layout = tab.layout.replacing(old.id, with: .pane(pane)); tab.activePane = pane
            if wasZoomed { tab.zoom(pane) }
            rebuildWorkspace(); select(tab)
        } else {
            let tab = TerminalTab(pane); tabs.append(tab); selectedTab = tab
            rebuildWorkspace(); select(tab)
        }
    }
    func open(_ profile: SessionProfile, reusingIdlePane: Bool = true) {
        guard isSecurityUnlocked else { return }
        if profile.kind.isFileSession { openFiles(for: profile, directory: profile.initialDirectory); return }
        presentConnection(makePane(profile), reusingIdlePane: reusingIdlePane)
    }
    func open(_ profiles: [SessionProfile]) {
        var reuse = true
        for profile in profiles {
            open(profile, reusingIdlePane: reuse)
            // Even an immediate connection failure must retain its own tab.
            if !profile.kind.isFileSession { reuse = false }
        }
    }
    #if OSHELL_TEST_HARNESS
    /// Real external-session lifecycle in an isolated test, without showing a window.
    func openMemoryFixtureWithoutActivation(_ request: ZOCLaunchRequest) throws {
        precondition(AppTestHarness.background)
        var profile = try request.profile()
        profile.sshAuthenticationMethods = [.password]
        let group = try SSHConnectionGroup(profile: profile, external: true)
        presentConnection(makePane(profile, oneTimePassword: request.password,
            terminalType: request.terminalType, connectionGroup: group), reusingIdlePane: false)
    }
    #endif
    func openExternal(_ request: ZOCLaunchRequest) {
        guard isSecurityUnlocked else { return }
        do {
            let profile = try ExternalKeepAliveSettings.applying(to: request.profile())
            let group = try SSHConnectionGroup(profile: profile, external: true)
            presentConnection(makePane(profile, oneTimePassword: request.password, terminalType: request.terminalType, connectionGroup: group))
            show(); NSApp.activate(ignoringOtherApps: true)
        } catch { Dialogs.message("无法打开外部启动会话，请检查连接参数。") }
    }
    /// Reorder the existing tab objects; sessions, pane splits and credentials stay attached.
    @discardableResult func reorderTab(_ id: UUID, before: UUID?, inGroup groupID: UUID? = nil) -> Bool {
        guard canUseTerminalWindow, let tab = tabs.first(where: { $0.id == id }) else { return false }
        if let root = customTabLayout {
            guard let groupID, let group = root.groups.first(where: { $0.id == groupID }), !group.isHidden,
                  before == nil || group.tabs.contains(before!) else { return false }
            if before == id { return true }
            if root.group(containing:id) !== group { guard moveTab(id,toGroup:groupID) else { return false } }
            var order = group.tabs.filter { $0 != id }
            order.insert(id,at:before.flatMap { order.firstIndex(of:$0) } ?? order.count)
            group.tabs = order
            // Keep the merged/global strip consistent without reordering other groups.
            let members = Set(order), objects = Dictionary(uniqueKeysWithValues:tabs.map { ($0.id,$0) })
            let slots = tabs.indices.filter { members.contains(tabs[$0].id) }
            for (slot,member) in zip(slots,order) { if let object = objects[member] { tabs[slot] = object } }
            select(tab); refreshSelection()
        } else {
            guard groupID == nil, before == nil || tabs.contains(where: { $0.id == before }) else { return false }
            if before == id { return true }
            tabs.removeAll { $0.id == id }
            tabs.insert(tab,at:before.flatMap { target in tabs.firstIndex { $0.id == target } } ?? tabs.count)
            if arrangement != .tabs { rebuildWorkspace() }
            select(tab)
        }
        return true
    }
    /// Each visible strip is an independent numbering scope. The underlying
    /// UUID remains the identity when closing/moving tabs changes ordinals.
    var tabNumbers: [UUID: Int] {
        let groups = customTabLayout?.groups.map(\.tabs) ?? [tabs.map(\.id)]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { ids in ids.enumerated().map { ($0.element, $0.offset + 1) } })
    }
    var numberedTabs: [TerminalTab] {
        guard let layout = customTabLayout else { return tabs }
        let visible = layout.groups.filter { !$0.isHidden }
        let group = visible.first { $0.id == activeTabGroupID }
            ?? visible.first { group in selectedTab.map { group.tabs.contains($0.id) } ?? false } ?? visible.first
        return group?.tabs.compactMap { id in tabs.first { $0.id == id } } ?? []
    }
    func refreshTabTitles() {
        let numbers = tabNumbers
        tabStrip.update(tabs: tabs, selected: selectedTab, numbers: numbers)
        for (group, strip) in groupStrips {
            strip.update(tabs: group.tabs.compactMap { id in tabs.first { $0.id == id } }, selected: tabs.first { $0.id == group.active }, numbers: numbers)
            configureGroupHeading(strip, group: group)
        }
        refreshTabGroupMenu()
    }
    private func recordTerminalOutput(_ pane: TerminalPane) {
        if isObservingSelectedTab, let tab = selectedTab, tab.layout.panes.contains(where: { $0 === pane }),
           tab.zoomedPane == nil || tab.zoomedPane === pane { return }
        guard !pane.isShutdown, tabs.contains(where: { $0.layout.panes.contains(where: { $0 === pane }) }) else { return }
        pane.markOutputUnread()
        // Called only on the first unread chunk; no per-byte counters or blinking timers.
        refreshTabTitles()
    }
    private func refreshSelection() {
        if isLocalTerminalWindow {
            if isObservingSelectedTab { selectedTab?.markOutputRead() }
            tabStrip.update(tabs: tabs, selected: selectedTab, numbers: tabNumbers)
            if let pane = selectedTab?.activePane {
                pane.setHeaderHidden(true)
                window?.title = "本地终端 · " + pane.title
            }
            return
        }
        loadedAI?.bind(selectedTab?.activePane)
        refreshSessionLinkAddButton(); refreshToolbarActions()
        if isObservingSelectedTab { selectedTab?.markOutputRead() }
        let visibleCount = visibleTerminalTabs.reduce(0) { $0 + ($1.zoomedPane == nil ? $1.layout.panes.count : 1) }
        for tab in tabs {
            let panes = tab.layout.panes
            for pane in panes {
                pane.setHeaderHidden(isDeepFocus || panes.count < 2)
                pane.closeButton.isHidden = panes.count < 2
                pane.setSelected(tab === selectedTab && pane === tab.activePane, showFocusIndicator: visibleCount > 1)
            }
        }
        let activeIDs = Set(tabs.flatMap { $0.layout.panes }.filter { !$0.isBlank }.map { $0.profile.id })
        sessionSidebar.activeProfileIDs = activeIDs
        sessionLinkBar.activeProfileIDs = activeIDs
        refreshTabTitles(); refreshStatus()
    }
    func rebuildWorkspace() {
        let hadTerminalFocus = window?.firstResponder is OShellTerminal
        if hadTerminalFocus { window?.makeFirstResponder(nil) }
        defer {
            if hadTerminalFocus, let pane = selectedTab?.activePane, pane.terminal.window === window, !pane.terminal.isHiddenOrHasHiddenAncestor {
                pane.activate()
            }
        }
        // Detach existing terminal views before disposing of the old arrangement.
        // No PTY or session is created or stopped by rearranging.
        tabs.forEach { $0.displayView.removeFromSuperview() }
        arrangingView = nil; groupStrips.removeAll(); reconcileTabGroups()
        tabStrip.isHidden = customTabLayout != nil || (isLocalTerminalWindow && tabs.count < 2)
        tabStripHeight.constant = tabStrip.isHidden ? 0 : TabStripView.barHeight
        if let customTabLayout {
            if let root = buildTabGroupView(customTabLayout) {
                let view = TabArrangementView(root: root); arrangingView = view; install(view)
            } else { install(hiddenTabGroupsView()) }
        } else if let selectedTab, arrangement == .tabs { install(selectedTab.displayView) }
        else if !tabs.isEmpty {
            let view = TabArrangementView(tabs: tabs, mode: arrangement)
            arrangingView = view; install(view); view.equalize()
        } else { showWelcome() }
        refreshTerminalChrome()
        terminalHost.layoutSubtreeIfNeeded()
        tabs.forEach { $0.restoreDividerPositionsIfNeeded() }
        let visible = visibleTerminalTabs
        visible.flatMap { $0.layout.panes }.forEach { $0.prepareForDisplay() }
        refreshSelection()
    }
    func updateGroupSelection(_ tab: TerminalTab?, group: UUID?) {
        guard tab == nil || tabs.contains(where: { $0 === tab }) else { return }
        selectedTab = tab; activeTabGroupID = group
    }
    func select(_ tab: TerminalTab, focus: Bool = true) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        let restoreTerminalFocus = focus || window?.firstResponder is OShellTerminal
        selectedTab = tab
        if let zoomed = tab.zoomedPane, zoomed !== tab.activePane { tab.zoom(tab.activePane); rebuildWorkspace() }
        if let group = customTabLayout?.group(containing: tab.id) { activeTabGroupID = group.id }
        if let group = customTabLayout?.group(containing: tab.id), group.active != tab.id || group.isHidden {
            group.isHidden = false; group.active = tab.id; rebuildWorkspace()
        }
        if customTabLayout == nil, arrangement == .tabs, tab.displayView.superview !== terminalHost {
            install(tab.displayView)
        }
        terminalHost.layoutSubtreeIfNeeded()
        tab.restoreDividerPositionsIfNeeded()
        tab.layout.panes.forEach { $0.prepareForDisplay() }
        // Clicking another visible terminal changes focus without rebuilding the grid.
        if restoreTerminalFocus, window?.firstResponder !== tab.activePane.terminal { tab.activePane.activate() }
        refreshSelection(); tabStrip.revealSelection()
        groupStrips.first { $0.0.tabs.contains(tab.id) }?.1.revealSelection()
        if arrangement != .tabs || customTabLayout != nil {
            // Selection updates the tab strips and headers. Resolve their layout
            // before scrolling, otherwise the target can still have stale bounds.
            terminalHost.layoutSubtreeIfNeeded()
            arrangingView?.reveal(tab.activePane.view)
        }
    }
    func arrange(_ mode: TabArrangement) {
        if mode != .tabs, let root = customTabLayout, root.groups.contains(where: { $0.name != nil }) {
            customTabLayout = arrangedGroupTree(root.groups, mode: mode)
        } else { customTabLayout = nil }
        arrangement = mode
        if customTabLayout == nil, selectedTab == nil { selectedTab = tabs.first }
        rebuildWorkspace()
        if let selectedTab { select(selectedTab) }
    }
    @objc func changeArrangement(_ sender: NSMenuItem) {
        if let mode = TabArrangement(rawValue: sender.tag) { arrangeGroups(mode) }
    }
    func arrangeGroups(_ mode: TabArrangement) {
        guard mode != .tabs else { arrange(.tabs); return }
        let existing = Dictionary(uniqueKeysWithValues: (customTabLayout?.groups ?? []).compactMap { group in group.active.map { ($0, group) } })
        let groups = tabs.map { tab -> TabGroupNode in
            // Keep the existing group's metadata on its active tab when splitting.
            if let group = existing[tab.id] {
                group.tabs = [tab.id]; group.isHidden = false; return group
            }
            return TabGroupNode(tabs: [tab.id], active: tab.id)
        }
        customTabLayout = arrangedGroupTree(groups, mode: mode)
        arrangement = mode
        if selectedTab == nil { selectedTab = tabs.first }
        rebuildWorkspace()
        if let selectedTab { select(selectedTab) }
    }
    @objc func changeSplitArrangement(_ sender: NSMenuItem) {
        guard let mode = TabArrangement(rawValue: sender.tag) else { return }
        customTabLayout = nil
        arrange(mode)
    }
    private func close(_ tab: TerminalTab, focusRemainingTerminal: Bool = true) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        if isLocalTerminalWindow && tabs.count == 1 {
            if tab.activePane.hasActiveProcess { window?.performClose(nil) } else { window?.close() }
            return
        }
        if tab.layout.panes.contains(where: \.hasActiveProcess),
           !Dialogs.confirmTabClose("关闭此标签？", text: "此标签中的连接、本机工具与文件传输会结束。") { return }
        let wasSelected = selectedTab === tab
        var groupNeighbor: TerminalTab?
        if let group = customTabLayout?.group(containing: tab.id), let position = group.tabs.firstIndex(of: tab.id) {
            let remaining = group.tabs.filter { $0 != tab.id }
            if !remaining.isEmpty {
                let nextID = remaining[max(0, position - 1)]
                groupNeighbor = tabs.first { $0.id == nextID }
                if group.active == tab.id { group.active = nextID }
            }
        }
        tab.layout.panes.forEach { $0.shutdown() }; tab.displayView.removeFromSuperview(); tabs.remove(at: index)
        tabHistory.removeAll { $0 == tab.id }
        if wasSelected {
            let visible = tabs.filter { customTabLayout?.group(containing: $0.id)?.isHidden != true }
            let previous = tabs.prefix(index).last { customTabLayout?.group(containing: $0.id)?.isHidden != true }
            selectedTab = groupNeighbor ?? previous ?? visible.first
            if let selectedTab { activeTabGroupID = customTabLayout?.group(containing: selectedTab.id)?.id }
        }
        rebuildWorkspace()
        if let selectedTab { select(selectedTab, focus: focusRemainingTerminal) }
        scheduleIdleMemoryReclaim()
    }
    private func scheduleIdleMemoryReclaim() {
        idleMemoryReclaimer.schedule(isIdle: { [weak self] in
            self?.inputPanes.allSatisfy { $0.isIdleForMemoryReclaim } == true
        }, clearSharedCaches: { [weak self] in self?.tabs.isEmpty == true })
    }
    @objc func closeTab() { if fileHost?.hideIfFocused() == true { return }; if let tab = selectedTab { close(tab) } }
    @objc func closePane() {
        if fileHost?.hideIfFocused() == true { return }
        guard let tab = selectedTab else { window?.performClose(nil); return }
        closeSessionPane(tab.activePane)
    }
    func closeSessionPane(_ pane: TerminalPane) {
        guard let tab = tabs.first(where: { $0.layout.panes.contains(where: { $0 === pane }) }) else { return }
        // Capture focus before confirmation/rebuilding. A quick-send broadcast
        // may synchronously close several ended panes while editing the bar.
        let focusedPane = inputPanes.first { window?.firstResponder === $0.terminal }
        let panes = tab.layout.panes
        guard panes.count > 1 else { close(tab, focusRemainingTerminal: focusedPane != nil); return }
        if pane.hasActiveProcess, !Dialogs.confirmTabClose("关闭此分屏会话？", text: "此分屏中的连接、本机工具与文件传输会结束，其他分屏保持连接。") { return }
        if tab.restoreZoom() { rebuildWorkspace() }
        guard let index = panes.firstIndex(where: { $0 === pane }) else { return }
        tab.layout.releaseInputFocus()
        guard let layout = tab.layout.removing(pane.id) else { return }
        pane.shutdown()
        scheduleIdleMemoryReclaim()
        tab.layout = layout
        if tab.activePane === pane { tab.activePane = layout.panes[min(index, layout.panes.count - 1)] }
        rebuildWorkspace()
        if let focusedPane {
            if !focusedPane.isShutdown { focusedPane.activate() }
            else { selectedTab?.activePane.activate() }
        }
    }
    @objc func closePaneFromTabMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }) else { return }
        closeSessionPane(tab.activePane)
    }
    @objc func splitVertical() { split(vertical: true) }
    @objc func splitHorizontal() { split(vertical: false) }
    private func split(vertical: Bool) {
        guard let tab = selectedTab else { newLocal(); return }
        if tab.restoreZoom() { rebuildWorkspace() }
        let original = tab.activePane
        guard let pane = replica(of: original) else { return }
        let splitter = TerminalSplitView(); splitter.isVertical = vertical; splitter.dividerStyle = .thin
        let frame = original.view.frame
        tab.layout.releaseInputFocus()
        original.view.removeFromSuperview()
        splitter.frame = frame; splitter.addArrangedSubview(original.view); splitter.addArrangedSubview(pane.view)
        let node = PaneLayout.split(splitter, .pane(original), .pane(pane))
        tab.layout = tab.layout.replacing(original.id, with: node); tab.activePane = pane
        rebuildWorkspace(); select(tab); splitter.adjustSubviews()
        let extent = vertical ? splitter.bounds.width : splitter.bounds.height
        splitter.setPosition(extent / 2, ofDividerAt: 0)
        pane.activate()
    }
    private func confirmHostKeyChange(_ old: TerminalPane, change: SSHHostKeyChange) {
        PopupPresentation.enqueueTopLevelModal(over: window) { [weak self, weak old] in
            guard let self, let old, self.isSecurityUnlocked,
                  let tab = self.tabs.first(where: { $0.layout.panes.contains(where: { $0 === old }) }),
                  !old.isShutdown, old.ended, !old.isRunningLocalTool else { return }
            let alert = PopupAlert.terminalOperation(); alert.messageText = "SSH 主机密钥已变化"
            alert.informativeText = "目标：\(change.target)\n\n旧指纹：\n\(change.oldFingerprints.joined(separator: "\n"))\n\n本次服务器提供的新指纹：\n\(change.newFingerprint)\n\n服务器可能已更换或重装，也可能连接到了其他设备。请核对新指纹。确认后只清理该地址和端口的旧记录，并重新连接；新密钥仍需通过正常的 SSH 信任确认。"
            alert.addButton(withTitle: "清理旧记录并重新连接"); alert.addButton(withTitle: "取消")
            alert.buttons[0].keyEquivalent = ""; alert.buttons[1].keyEquivalent = "\r"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard !old.isShutdown, old.ended, !old.isRunningLocalTool, self.tabs.contains(where: { $0 === tab }), tab.layout.panes.contains(where: { $0 === old }) else { return }
            do {
                let pane = self.makeReplicatedPane(from: old)
                try change.removeConfirmedRecords()
                if tab.restoreZoom() { self.rebuildWorkspace() }
                old.shutdown(); pane.preserveScrollback(from: old)
                tab.layout = tab.layout.replacing(old.id, with: .pane(pane)); tab.activePane = pane
                self.rebuildWorkspace(); self.select(tab)
            } catch { Dialogs.message(error.localizedDescription) }
        }
    }
    @objc func reconnect() {
        guard let tab = selectedTab else { return }
        reconnectPane(tab.activePane)
    }
    private func reconnectPane(_ old: TerminalPane) {
        guard isSecurityUnlocked, !old.isShutdown, let tab = tabs.first(where: { $0.layout.panes.contains(where: { $0 === old }) }) else { return }
        if old.hasActiveProcess, !Dialogs.confirm("重新连接？", text: "当前连接或本机工具将结束，并重新建立原会话连接。", action: "重新连接", terminalOperation: true) { return }
        guard let pane = replica(of: old) else { return }
        if tab.restoreZoom() { rebuildWorkspace() }
        old.shutdown()
        pane.preserveScrollback(from: old)
        tab.layout = tab.layout.replacing(old.id, with: .pane(pane)); tab.activePane = pane
        rebuildWorkspace(); select(tab)
    }
    @objc func findInTerminal() {
        if let manager = NSApp.keyWindow?.windowController as? SessionManager { manager.focusSearch(); return }
        guard NSApp.keyWindow == nil || NSApp.keyWindow === window, window?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        selectedTab?.activePane.searchPanel.show()
    }
    @objc func findNextInTerminal() { selectedTab?.activePane.searchPanel.navigate(next: true) }
    @objc func findPreviousInTerminal() { selectedTab?.activePane.searchPanel.navigate(next: false) }
    @objc func toggleLogging() {
        guard let pane = selectedTab?.activePane, let window else { return }
        if pane.isLogging { pane.stopLogging(); return }
        guard !PopupPresentation.blocksTopLevelPresentation(over: window) else { PopupPresentation.focusActiveModal(); return }
        let panel = NSSavePanel(); panel.title = "保存终端日志"; panel.canCreateDirectories = true
        let date = DateFormatter(); date.dateFormat = "yyyyMMdd-HHmmss"
        let safeName = pane.title.replacingOccurrences(of: "/", with: "_")
        panel.nameFieldStringValue = "\(safeName)-\(date.string(from: Date())).log"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url, !pane.ended else { return }
            do { try pane.startLogging(to: url) } catch { Dialogs.message(error.localizedDescription) }
        }
    }
    @objc func showPreferences() {
        if isLocalTerminalWindow && !isSecurityUnlocked {
            PopupPresentation.performTopLevelModal(over: window) {
                let settings = WindowSizeSettingsControl(currentSize: window?.contentView?.bounds.size)
                let alert = PopupAlert(); alert.messageText = "窗口设置"
                settings.frame.size = settings.fittingSize
                alert.accessoryView = settings
                alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "取消")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                do { try settings.save() } catch { Dialogs.message(error.localizedDescription) }
            }
            return
        }
        editPreferences(appearanceSelected: false)
    }
    @objc func showAppearancePreferences() { editPreferences(appearanceSelected: true) }
    func editPreferences(appearanceSelected: Bool, updatesSelected: Bool = false, storageSelected: Bool = false, aiSelected: Bool = false) {
        PopupPresentation.performTopLevelModal(over: window) {
            let storageView = StorageSettingsView(workspace: self)
            let securityView = SecuritySettingsView(workspace: self)
            let titleView = SessionTitleSettingsView()
            let imagePasteView = ImagePasteSettingsControl()
            let fileManagementView = FileManagementSettingsView()
            let clockSettings = TerminalClockSettingsView(configuration.preferences)
            let quickHistorySettings = QuickSendHistorySettingsControl()
            let windowSizeSettings = WindowSizeSettingsControl(currentSize: window.map { $0.contentRect(forFrameRect: $0.frame).size })
            var selectionView: TerminalSelectionSettingsView?
            var localShortcut: ShortcutOverride?
            var sidebarVisible = sessionSidebarVisible
            var visualTheme = WorkspaceVisualThemePreferences.current
            var syncDockIcon = WorkspaceVisualThemePreferences.syncDockIcon
            let updateSettings = UpdateSettingsView(preferences: configuration.preferences)
            guard let preferences = Dialogs.preferences(configuration.preferences, appearanceSelected: appearanceSelected, updatesSelected: updatesSelected, storageSelected: storageSelected, storageView: storageView, securityView: securityView, titleView: titleView, imagePasteView: imagePasteView, fileManagementView: fileManagementView, clockView: clockSettings, selectionView: { autoCopy, trim in
                let view = TerminalSelectionSettingsView(autoCopy: autoCopy, trimOptions: trim); selectionView = view; return view
            }, localShortcutSelection: { localShortcut = $0 }, sidebarVisible: sessionSidebarVisible, sidebarSelection: { sidebarVisible = $0 }, visualThemeSelection: { visualTheme = $0; syncDockIcon = $1 }, windowSizeView: windowSizeSettings, quickHistoryView: quickHistorySettings, updateSettingsView: updateSettings) else { return }
            if appUpdater.isBusy && preferences.updateRepository != configuration.preferences.updateRepository { Dialogs.message("更新正在进行，请完成或取消后再修改更新仓库。"); return }
            var value = configuration; value.preferences = preferences
            guard saveConfiguration(value) else { return }
            LocalTerminalUpdate.setEnabled(updateSettings.installTerminal.state == .on)
            TerminalClockView.fullscreenOnlyPreference = clockSettings.fullscreenOnly.state == .on
            for workspace in windowCoordinator?.workspaces ?? [self] { workspace.clockView.apply(workspace.configuration.preferences) }
            do {
                let openProfiles = (windowCoordinator?.workspaces ?? [self]).flatMap { $0.inputPanes.filter { !$0.isBlank }.map(\.profile) }
                try titleView.apply(profiles: configuration.profiles + openProfiles)
            } catch { Dialogs.message("标题设置未保存：" + error.localizedDescription) }
            do { try fileManagementView.apply() } catch { Dialogs.message("文件管理设置未保存：" + error.localizedDescription) }
            do { try imagePasteView.apply() } catch { Dialogs.message("图片粘贴设置未保存：" + error.localizedDescription) }
            if let selection = try? selectionView?.values() { selection.save() }
            do { try windowSizeSettings.save() }
            catch { Dialogs.message("启动窗口大小未保存：" + error.localizedDescription) }
            do { try quickHistorySettings.apply() }
            catch { Dialogs.message("快速发送历史设置未保存：" + error.localizedDescription) }
            SessionSidebarPreferences.saveShortcut(localShortcut)
            ShortcutRuntime.install(preferences.keyboardShortcuts); setSessionSidebarVisible(sidebarVisible)
            do { try appUpdater.configure() } catch { Dialogs.message(error.localizedDescription) }
            let applied = configuration.preferences
            ApplicationAppearance.apply(applied.interfaceTheme)
            WorkspaceVisualThemePreferences.apply(theme: visualTheme, syncDockIcon: syncDockIcon)
            LocalTerminalTheme.publish(applied, explicitSettingsSave: true)
            tabs.flatMap { $0.layout.panes }.forEach { $0.apply(applied) }; refreshTerminalChrome(); refreshSelection()
            do { try storageView.applySelection() } catch { Dialogs.message("同步设置未保存：" + error.localizedDescription) }
            do { try securityView.applySelection() } catch { Dialogs.message("Touch ID 设置未完成：" + error.localizedDescription) }
        }
    }
    @objc func syncWebDAVNow() { showSyncStatus(); windowCoordinator?.webDAV.sync(interactive: true) }
    @objc func reloadSharedConfiguration() { windowCoordinator?.reloadSharedConfiguration(interactive: true) }
    @objc func lockPasswords() { windowCoordinator?.webDAV.cancel(); store.masterPassword = nil; PasswordVault.shared.lock(); windowCoordinator?.webDAV.readinessChanged() }
    @discardableResult func selectTab(number: Int) -> Bool {
        let candidates = numberedTabs
        guard canUseTerminalWindow, window?.attachedSheet == nil, NSApp.modalWindow == nil,
              number > 0, number <= candidates.count else { return false }
        select(candidates[number - 1]); return true
    }
    @objc func selectNumberedTab(_ sender: NSMenuItem) { _ = selectTab(number: sender.tag) }
    @objc func chooseTabNumber() {
        guard canUseTerminalWindow, !numberedTabs.isEmpty else { return }
        PopupPresentation.performTopLevelModal(over: window) {
            let alert = PopupAlert(); alert.messageText = "跳转到标签"
            alert.informativeText = "输入当前分屏窗口的标签编号（1–\(numberedTabs.count)）；各标签的快捷键可在设置中自定义。"
            alert.addButton(withTitle: "跳转"); alert.addButton(withTitle: "取消")
            let input = NSTextField(string: String(selectedTab.flatMap { tabNumbers[$0.id] } ?? 1))
            input.identifier = .init("tab.number"); input.setAccessibilityLabel("标签编号")
            input.frame = NSRect(x: 0, y: 0, width: 320, height: 26)
            alert.accessoryView = input; alert.window.initialFirstResponder = input
            while alert.runModal() == .alertFirstButtonReturn {
                let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(text), selectTab(number: number) { return }
                alert.informativeText = "请输入当前分屏窗口内 1–\(numberedTabs.count) 范围的有效编号。"; input.selectText(nil)
            }
        }
    }
    @objc func nextTab() { cycleTab(1) }
    @objc func previousTab() { cycleTab(-1) }
    @objc func refreshCurrentHostIdentity() { selectedTab?.activePane.refreshHostIdentity() }
    @objc func lastUsedTab() {
        guard window?.attachedSheet == nil, NSApp.modalWindow == nil,
              let id = tabHistory.first(where: { $0 != selectedTab?.id && customTabLayout?.group(containing: $0)?.isHidden != true }),
              let tab = tabs.first(where: { $0.id == id }) else { return }
        select(tab)
    }
    private func cycleTab(_ delta: Int) {
        let visible = tabs.filter { customTabLayout?.group(containing: $0.id)?.isHidden != true }
        guard window?.attachedSheet == nil, NSApp.modalWindow == nil, !visible.isEmpty else { return }
        guard let tab = selectedTab, let index = visible.firstIndex(where: { $0 === tab }) else { select(delta > 0 ? visible[0] : visible[visible.count - 1]); return }
        select(visible[(index + delta + visible.count) % visible.count])
    }
    private func refreshStatus() {
        refreshOperatorState()
        let panes = tabs.flatMap { $0.layout.panes }
        arrangementButton.isEnabled = !tabs.isEmpty || customTabLayout != nil
        splitArrangementButton.isEnabled = arrangementButton.isEnabled
        for (button, grouped) in [(arrangementButton, true), (splitArrangementButton, false)] {
            for item in button.menu?.items.dropFirst() ?? [] {
                item.state = (grouped ? customTabLayout != nil : customTabLayout == nil) && item.tag == arrangement.rawValue ? .on : .off
            }
        }
        if let pane = selectedTab?.activePane {
            window?.title = "\(tabs.count) 个标签 · \(panes.count) 个终端 | \(pane.title)\(pane.isLogging ? " · 日志记录中" : "")\(pane.isTransferring ? " · 文件传输中" : "") — OShell"
            setCompactButtonTitle(pane.isLogging ? "停止记录" : "记录", for: recordButton); recordButton.isEnabled = !pane.ended
            recordButton.image = (pane.isLogging ? WorkspaceToolbarIcon.stopRecording : .record).image
            recordButton.contentTintColor = pane.isLogging ? .systemRed : nil
        } else { window?.title = tabs.isEmpty ? "OShell" : "\(tabs.count) 个标签 · \(panes.count) 个终端 · 当前无活动标签 — OShell"; setCompactButtonTitle("记录", for: recordButton); recordButton.isEnabled = false; recordButton.image = WorkspaceToolbarIcon.record.image; recordButton.contentTintColor = nil }
        let recordLabel = selectedTab?.activePane.isLogging == true ? "停止记录终端日志" : "记录终端日志"
        recordButton.toolTip = recordLabel; recordButton.setAccessibilityLabel(recordLabel)
        modernHeaderBar?.refresh()
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if isLocalTerminalWindow, ![
            #selector(newWindow), #selector(newLocal), #selector(closePane), #selector(closeTab),
            #selector(findInTerminal), #selector(findNextInTerminal), #selector(findPreviousInTerminal),
            #selector(nextTab), #selector(previousTab), #selector(lastUsedTab), #selector(selectNumberedTab(_:)), #selector(chooseTabNumber),
            #selector(toggleLogging), #selector(showAbout), #selector(showOpenSourceLicenses),
            #selector(showPreferences), #selector(showAppearancePreferences), #selector(showUpdatePreferences),
            #selector(checkForUpdates), #selector(lockPasswords), #selector(changeMasterPassword), #selector(clearMasterPassword),
            #selector(toggleFocusFullscreen)
        ].contains(menuItem.action) { return false }
        if isLocalTerminalWindow && !isSecurityUnlocked, [
            #selector(showAppearancePreferences), #selector(showUpdatePreferences), #selector(checkForUpdates),
            #selector(lockPasswords), #selector(changeMasterPassword), #selector(clearMasterPassword)
        ].contains(menuItem.action) { return false }
        if menuItem.action == #selector(toggleDeepFocus) {
            menuItem.title = isDeepFocus ? "退出全心专注" : "全心专注"
            menuItem.state = isDeepFocus ? .on : .off
            return isSecurityUnlocked && window?.attachedSheet == nil && NSApp.modalWindow == nil
        }
        if menuItem.action == #selector(toggleFocusFullscreen), isLocalTerminalWindow {
            let fullscreen = window?.styleMask.contains(.fullScreen) == true
            menuItem.title = fullscreen ? "退出全屏" : "进入全屏"; menuItem.state = fullscreen ? .on : .off
            return window?.attachedSheet == nil && NSApp.modalWindow == nil
        }
        if menuItem.action == #selector(toggleFocusFullscreen) {
            menuItem.title = focusFullscreenRequested || isFocusFullscreen ? "退出专注全屏" : "专注全屏"
            menuItem.state = isFocusFullscreen ? .on : .off
            return isSecurityUnlocked && window?.attachedSheet == nil && NSApp.modalWindow == nil
        }
        if menuItem.action == #selector(togglePaneZoom) {
            menuItem.title = selectedTab?.zoomedPane == nil ? "放大当前分屏" : "恢复分屏布局"
            return isSecurityUnlocked && (selectedTab?.layout.panes.count ?? 0) > 1
        }
        if [#selector(nextPane), #selector(previousPane)].contains(menuItem.action) { return isSecurityUnlocked && (selectedTab?.layout.panes.count ?? 0) > 1 }
        let blockedByPopup = PopupPresentation.blocksTopLevelPresentation(over: window)
        if menuItem.action == #selector(showQuickSessionSwitcher) { return isSecurityUnlocked && !blockedByPopup }
        if menuItem.action == #selector(checkForUpdates) {
            menuItem.title = appUpdater.hasPendingInstallation ? "安装已下载的更新…" : "检查更新…"
            return isSecurityUnlocked && !blockedByPopup && appUpdater.canCheck
        }
        if menuItem.action == #selector(showUpdatePreferences) { return isSecurityUnlocked && !blockedByPopup }
        if menuItem.action == #selector(clearMasterPassword) { return isSecurityUnlocked && configuration.hasMasterPassword && !blockedByPopup }
        if [#selector(showPreferences), #selector(showAppearancePreferences), #selector(showSyncPreferences), #selector(showSyncStatus),
            #selector(showAbout), #selector(showOpenSourceLicenses), #selector(changeMasterPassword),
            #selector(showSessionManager), #selector(showHighlights), #selector(showFiles), #selector(showQuickCommands),
            #selector(showGlobalProxySettings), #selector(showProxyManager), #selector(showSessionDefaults),
            #selector(newSession), #selector(importSessions), #selector(exportSessions),
            #selector(configureSyncInput), #selector(resolvePendingSharedConflicts), #selector(discardPendingSharedConflicts)].contains(menuItem.action) {
            return !blockedByPopup
        }
        if menuItem.action == #selector(editCurrentSessionProfile) { return canEditCurrentSessionProfile && !blockedByPopup }
        if [#selector(splitVertical), #selector(splitHorizontal)].contains(menuItem.action) { return isSecurityUnlocked && selectedTab != nil && !blockedByPopup }
        if menuItem.action == #selector(showCurrentSessionProperties) { return selectedTab?.activePane.canEditLiveKeepAlive == true && !blockedByPopup }
        if menuItem.action == #selector(authorizeAgentFromTab(_:)) {
            return isSecurityUnlocked && !blockedByPopup && tabs.first(where: { $0.id == menuItem.representedObject as? UUID })?.activePane.agentEligible == true
        }
        if menuItem.action == #selector(toggleSessionSidebar) { menuItem.state = sessionSidebarVisible ? .on : .off; return isSecurityUnlocked && !isFocusFullscreen && !blockedByPopup }
        if menuItem.action == #selector(toggleSessionLinkBar) { menuItem.state = configuration.sessionLinks.visible ? .on : .off; return true }
        if menuItem.action == #selector(toggleQuickSendBar) { menuItem.state = quickSendBar.isHidden ? .off : .on; return !isDeepFocus }
        if [#selector(changeArrangement(_:)), #selector(changeSplitArrangement(_:))].contains(menuItem.action) {
            let grouped = menuItem.action == #selector(changeArrangement(_:))
            menuItem.state = (grouped ? customTabLayout != nil : customTabLayout == nil) && menuItem.tag == arrangement.rawValue ? .on : .off
            return !tabs.isEmpty || customTabLayout != nil
        }
        if [#selector(editSession), #selector(deleteSession)].contains(menuItem.action) { return selectedProfile != nil && !blockedByPopup }
        if menuItem.action == #selector(findInTerminal) { return NSApp.keyWindow?.windowController is SessionManager || (selectedTab != nil && NSApp.keyWindow === window) }
        if [#selector(findNextInTerminal), #selector(findPreviousInTerminal)].contains(menuItem.action) { return selectedTab != nil && NSApp.keyWindow === window && !blockedByPopup }
        if menuItem.action == #selector(closePane) {
            let ownsKeyFocus = NSApp.keyWindow == nil || NSApp.keyWindow === window
            return canUseTerminalWindow && ownsKeyFocus && !blockedByPopup
        }
        if menuItem.action == #selector(closeTab) {
            let ownsKeyFocus = NSApp.keyWindow == nil || NSApp.keyWindow === window
            return selectedTab != nil && ownsKeyFocus && !blockedByPopup
        }
        if [#selector(toggleLogging), #selector(reconnect)].contains(menuItem.action) { return selectedTab != nil && !blockedByPopup }
        if menuItem.action == #selector(moveSelectedTabToNewWindow) { return selectedTab != nil && windowCoordinator != nil && window?.attachedSheet == nil && NSApp.modalWindow == nil }
        if menuItem.action == #selector(refreshCurrentHostIdentity) { return selectedTab?.activePane.canRefreshHostIdentity == true }
        if menuItem.action == #selector(selectNumberedTab(_:)) { return canUseTerminalWindow && menuItem.tag > 0 && menuItem.tag <= numberedTabs.count && NSApp.keyWindow === window && window?.attachedSheet == nil && NSApp.modalWindow == nil }
        if menuItem.action == #selector(chooseTabNumber) { return canUseTerminalWindow && !numberedTabs.isEmpty && NSApp.keyWindow === window && window?.attachedSheet == nil && NSApp.modalWindow == nil }
        if [#selector(nextTab), #selector(previousTab), #selector(lastUsedTab)].contains(menuItem.action) { return tabs.count > 1 && window?.attachedSheet == nil && NSApp.modalWindow == nil }
        return true
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let canTransferStandaloneFiles = survivingFileWindowOwner != nil
        let running = activeProcessCount
        let files = fileWindows.filter { $0.hasActiveOperation && ($0.isDocked || !canTransferStandaloneFiles) }.count
        guard running == 0 && files == 0 || Dialogs.confirm("关闭此窗口？", text: "此窗口的 \(running) 个终端连接和 \(files) 个文件操作会结束；其他窗口保持运行。", action: "关闭窗口", terminalOperation: true) else { return false }
        return true
    }
    var activeProcessCount: Int { tabs.flatMap { $0.layout.panes }.filter(\.hasActiveProcess).count }
    var activeFileOperationCount: Int { fileWindows.filter(\.hasActiveOperation).count }
    @objc func newWindow() { windowCoordinator?.requestWorkspaceWindow() }
    @objc func moveSelectedTabToNewWindow() {
        guard let id = selectedTab?.id else { return }
        _ = detachTab(id)
    }
    @objc func moveTabToNewWindow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        _ = detachTab(id)
    }
    /// Only an unaccepted release outside the source window (or outside the
    /// active tab strip when fullscreen) tears off a tab. Internal reorder/split
    /// drops and cancelled drags must remain no-ops here.
    @discardableResult func finishTabDrag(_ id: UUID, at point: NSPoint, operation: NSDragOperation, cancelled: Bool) -> WorkspaceController? {
        guard !cancelled, operation.isEmpty, let window, window.isVisible, !window.isMiniaturized,
              NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(point) }) else { return nil }
        if window.styleMask.contains(.fullScreen) {
            let overOwnStrip = ([tabStrip] + groupStrips.map(\.1)).contains { strip in
                guard !strip.isHidden, strip.window === window else { return false }
                return window.convertToScreen(strip.convert(strip.bounds, to: nil)).insetBy(dx: -12, dy: -14).contains(point)
            }
            guard !overOwnStrip else { return nil }
        } else {
            guard !window.frame.insetBy(dx: -12, dy: -12).contains(point) else { return nil }
        }
        // A rejected drop over another frontmost OShell window at `point` must not
        // create a third window. Windows on inactive Spaces or occluded behind
        // other applications do not receive CoreDrag drops and must not block tear-off.
        let frontmostWindowNumber = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        if windowCoordinator?.workspaces.contains(where: { other in
            guard other !== self, let otherWindow = other.window,
                  otherWindow.isVisible, !otherWindow.isMiniaturized,
                  otherWindow.isOnActiveSpace, otherWindow.frame.contains(point) else { return false }
            return frontmostWindowNumber <= 0 || otherWindow.windowNumber == frontmostWindowNumber
        }) == true { return nil }
        return detachTab(id, at: point)
    }
    @discardableResult func detachTab(_ id: UUID, at point: NSPoint? = nil) -> WorkspaceController? {
        guard isSecurityUnlocked, !loadFailed, window?.attachedSheet == nil, NSApp.modalWindow == nil,
              let tab = tabs.first(where: { $0.id == id }), let windows = windowCoordinator else { return nil }
        let sourceFullscreen = window?.styleMask.contains(.fullScreen) == true
        let dropScreen = point.flatMap { pt in
            NSScreen.screens.first(where: { $0.frame.contains(pt) })
                ?? NSScreen.screens.first(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(pt) })
        }
        // Menu detach or same-display drag from a fullscreen window with remaining
        // tabs opens an independent Fullscreen Space; cross-display drag opens at
        // the drop point on the target display; moving the last tab closes the source.
        let separateSpace = sourceFullscreen && tabs.count > 1 && (dropScreen == nil || dropScreen == window?.screen)
        let destination = windows.makeWindow()
        if let targetWindow = destination.window,
           let screen = dropScreen ?? window?.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            var size = sourceFullscreen ? targetWindow.frame.size : (window?.frame.size ?? targetWindow.frame.size)
            size.width = min(size.width, visible.width); size.height = min(size.height, visible.height)
            if separateSpace || (sourceFullscreen && point == nil) {
                let origin = NSPoint(x: round(visible.midX - size.width / 2),
                                     y: round(visible.midY - size.height / 2))
                targetWindow.setFrame(NSRect(origin: origin, size: size), display: true)
            } else if let pt = point {
                let theme = WorkspaceVisualThemePreferences.current
                let headerHeight: CGFloat = theme == .classic ? (theme.toolbarHeight + 28) : ModernHeaderToolbarView.barHeight
                let linkHeight: CGFloat = (!destination.isFocusFullscreen && destination.configuration.sessionLinks.visible) ? (theme.linkBarHeight + 1) : 1
                let tabCenterFromTop = headerHeight + linkHeight + TabStripView.barHeight / 2
                let origin = NSPoint(x: min(max(round(pt.x - 120), visible.minX), visible.maxX - size.width),
                                     y: min(max(round(pt.y + tabCenterFromTop - size.height), visible.minY), visible.maxY - size.height))
                targetWindow.setFrame(NSRect(origin: origin, size: size), display: true)
            }
        }
        guard move(tab, to: destination) else { destination.window?.close(); return nil }
        if separateSpace, let target = destination.window, !target.styleMask.contains(.fullScreen) {
            target.toggleFullScreen(nil)
        }
        return destination
    }
    func externalTabSource(_ id: UUID, window sourceWindow: NSWindow, groupID: UUID?) -> WorkspaceController? {
        guard isSecurityUnlocked, !loadFailed, window?.isVisible == true, window?.attachedSheet == nil, NSApp.modalWindow == nil,
              let source = windowCoordinator?.workspaces.first(where: { $0.window === sourceWindow }), source !== self,
              source.isSecurityUnlocked, !source.loadFailed, sourceWindow.attachedSheet == nil,
              source.tabs.contains(where: { $0.id == id }), !tabs.contains(where: { $0.id == id }) else { return nil }
        if let groupID {
            guard let root = customTabLayout else { return nil }
            let allHidden = root.groups.allSatisfy(\.isHidden)
            guard root.groups.contains(where: { $0.id == groupID && (!$0.isHidden || allHidden) }) else { return nil }
        } else if let root = customTabLayout, !root.groups.allSatisfy(\.isHidden) {
            return nil
        }
        return source
    }
    @discardableResult func move(_ tab: TerminalTab, to destination: WorkspaceController, before: UUID? = nil, inGroup groupID: UUID? = nil) -> Bool {
        guard !destination.isLocalTerminalWindow, destination !== self, let index = tabs.firstIndex(where: { $0 === tab }),
              isSecurityUnlocked, destination.isSecurityUnlocked, !loadFailed, !destination.loadFailed,
              windowCoordinator != nil, windowCoordinator === destination.windowCoordinator, !destination.tabs.contains(where: { $0.id == tab.id }), window?.attachedSheet == nil,
              destination.window?.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        let group: TabGroupNode?
        if let root = destination.customTabLayout {
            let allHidden = root.groups.allSatisfy(\.isHidden)
            group = root.groups.first { $0.id == (groupID ?? destination.activeTabGroupID) && (!$0.isHidden || allHidden) }
                ?? (groupID == nil ? (root.groups.first { !$0.isHidden } ?? (allHidden ? root.groups.first : nil)) : nil)
            guard let group, before == nil || group.tabs.contains(before!) else { return false }
        } else {
            guard groupID == nil, before == nil || destination.tabs.contains(where: { $0.id == before }) else { return false }
            group = nil
        }
        let ids = Set(tab.layout.panes.map(\.id))
        syncTargets.subtract(ids); composerTargets.subtract(ids); quickSendSelected.subtract(ids)
        let restoreSourceFocus = tab.layout.releaseInputFocus()
        tab.displayView.removeFromSuperview(); tabs.remove(at: index); tabHistory.removeAll { $0 == tab.id }
        if selectedTab === tab { selectedTab = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)] }
        rebuildWorkspace(); refreshOperatorState()
        if restoreSourceFocus, let selectedTab { select(selectedTab) }
        destination.tabs.insert(tab, at: before.flatMap { target in destination.tabs.firstIndex { $0.id == target } } ?? destination.tabs.count)
        if let group {
            group.isHidden = false
            group.tabs.insert(tab.id, at: before.flatMap { group.tabs.firstIndex(of: $0) } ?? group.tabs.count)
            group.active = tab.id; destination.activeTabGroupID = group.id
        }
        destination.selectedTab = tab
        tab.layout.panes.forEach { destination.bindPane($0) }
        destination.rebuildWorkspace(); destination.select(tab); destination.refreshOperatorState()
        if tabs.isEmpty {
            // An empty source can be closed only after every live owner has
            // moved. shutdown() must not cancel an independent file transfer.
            let managers = fileWindows; fileWindows = []
            for manager in managers {
                manager.reassignWorkspace(destination)
                if !destination.fileWindows.contains(where: { $0 === manager }) { destination.fileWindows.append(manager) }
            }
        }
        // Present once, after the panes, callbacks and responder belong to
        // the destination. Closing an empty source first prevents an outgoing
        // fullscreen Space from capturing the new window before teardown.
        windowCoordinator?.activate(destination)
        if tabs.isEmpty { window?.close() }
        destination.show()
        return true
    }
    func receiveConfiguration(_ value: Configuration) {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let preferencesChanged = (try? encoder.encode(configuration.preferences)) != (try? encoder.encode(value.preferences))
        configuration = value; configurationRevision += 1
        applyLocalTerminalChrome()
        // A damaged/future local presentation file must never block shared data loading.
        try? SessionPins.reconcile(value)
        refreshSessionTitleDisplays()
        refreshTerminalChrome()
        refreshMasterWarning(); rebuildQuickLinks(); rebuildCommandMenu(); applyHighlightConfiguration()
        sessionManager?.reload(); commandManager?.reload(); highlightManager?.reload(); refreshSessionSidebar(); refreshWelcomeLaunchpad()
        if preferencesChanged {
            clockView.apply(value.preferences)
            tabs.flatMap { $0.layout.panes }.forEach { $0.apply(value.preferences) }
            quickSendBar.isHidden = isDeepFocus || !value.preferences.quickSendBarVisible
            quickSendHeight?.constant = quickSendBar.isHidden ? 0 : WorkspaceVisualThemePreferences.current.quickSendHeight
        }
        refreshQuickSendBar(); refreshSelection()
    }

    func applyWorkspaceVisualTheme() {
        let theme = WorkspaceVisualThemePreferences.current
        let scheme = configuration.preferences.colorScheme
        let termBg = NSColor(hex: scheme.background)
        guard !isLocalTerminalWindow else {
            tabStrip.refreshVisualTheme(terminalBackground: termBg, schemeIsDark: scheme.isDark)
            return
        }
        if let window {
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = theme == .classic ? .automatic : .none
            window.backgroundColor = theme.dynamicToolbarSurface
            if !window.styleMask.contains(.fullScreen), !isFocusFullscreen {
                if theme == .classic {
                    if window.styleMask.contains(.fullSizeContentView) {
                        window.styleMask.remove(.fullSizeContentView)
                    }
                    if window.titleVisibility != .visible {
                        window.titleVisibility = .visible
                    }
                    (window as? WorkspaceWindow)?.restoreNativeTrafficLights()
                } else {
                    if !window.styleMask.contains(.fullSizeContentView) {
                        window.styleMask.insert(.fullSizeContentView)
                    }
                    if window.titleVisibility != .hidden {
                        window.titleVisibility = .hidden
                    }
                    (window as? WorkspaceWindow)?.alignFusedTrafficLights()
                }
            } else if var saved = fullscreenWindowState {
                saved = FullscreenWindowState(
                    titleVisibility: theme == .classic ? .visible : .hidden,
                    fullSizeContent: theme != .classic,
                    buttons: saved.buttons
                )
                fullscreenWindowState = saved
            }
        }
        toolbarSurface.surfaceColor = theme.dynamicToolbarSurface
        toolbarSurface.needsDisplay = true
        (topToolbar?.enclosingScrollView as? WorkspaceToolbarHost)?.applyVisualTheme(theme)
        modernHeaderBar?.isHidden = (theme == .classic) || isFocusFullscreen
        modernHeaderBar?.refresh()
        let showSidebar = sessionSidebarVisible && isSecurityUnlocked && !isFocusFullscreen
        workspaceCardsHost?.applyCardPresentation(theme: theme, showSidebar: showSidebar, isFocusFullscreen: isFocusFullscreen)
        let activeIDs = Set(tabs.flatMap { $0.layout.panes }.filter { !$0.isBlank }.map { $0.profile.id })
        sessionSidebar.activeProfileIDs = activeIDs
        sessionSidebar.applyVisualTheme(theme)
        sessionSidebarButton.contentTintColor = (sessionSidebarButton.state == .on && theme != .classic) ? theme.dynamicReadableAccent : nil
        sessionLinkBar.activeProfileIDs = activeIDs
        sessionLinkBar.applyVisualTheme()
        if let sessionLinkHeight, !sessionLinkBar.isHidden, configuration.sessionLinks.visible {
            sessionLinkHeight.constant = theme.linkBarHeight
        }
        tabStrip.refreshVisualTheme(terminalBackground: termBg, schemeIsDark: scheme.isDark)
        groupStrips.forEach { $0.1.refreshVisualTheme(terminalBackground: termBg, schemeIsDark: scheme.isDark) }
        quickSendBar.applyVisualTheme(theme)
        if let quickSendHeight, !quickSendBar.isHidden {
            quickSendHeight.constant = theme.quickSendHeight
        }
        if theme == .classic {
            welcome.surfaceColor = .windowBackgroundColor
        } else {
            welcome.surfaceColor = NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return (scheme.isDark == dark && termBg != nil) ? termBg! : (theme.popupWindowSurface(dark: dark) ?? .windowBackgroundColor)
            }
        }
        welcomeLaunchpad.applyVisualTheme()
        welcomeBrandIcon?.image = NSApp.applicationIconImage
        refreshAgentIndicators()
    }
    func canQuit(forUpdate: Bool = false) -> Bool {
        let running = tabs.flatMap { $0.layout.panes }.filter(\.hasActiveProcess).count
        let fileOperations = fileWindows.filter(\.hasActiveOperation).count
        if running > 0 || fileOperations > 0 {
            let description = "\(running) 个终端及其文件传输会结束。" + (fileOperations > 0 ? "另有 \(fileOperations) 个文件操作将取消。" : "")
            if !Dialogs.confirm(forUpdate ? "安装更新并重新启动？" : "退出 OShell？", text: description, action: forUpdate ? "关闭会话并更新" : "退出", terminalOperation: true) { return false }
        }
        shutdown(); return true
    }
    func shutdown() { AgentCoordinator.shared.unregister(self); clockView.dispose(); loadedAI?.shutdown(); loadedAI = nil; sessionSidebar.dispose(); sessionManager?.close(); sessionManager = nil; commandManager?.close(); commandManager = nil; highlightManager?.close(); highlightManager = nil; customTabLayout = nil; groupStrips.removeAll(); terminalHost.clearPreview(); idleMemoryReclaimer.cancel(); fileWindows.forEach { $0.close() }; fileWindows = []; syncTargets = []; tabs.flatMap { $0.layout.panes }.forEach { $0.shutdown() }; tabs = []; selectedTab = nil }
    #if OSHELL_TEST_HARNESS
    var diagnosticSnapshot: [String: Any] {
        let panes = tabs.flatMap { $0.layout.panes }
        return ["tabs": tabs.count, "panes": panes.count, "composerCreated": loadedComposer != nil, "arrangement": arrangement.title,
                "selectedTabVisible": tabStrip.selectedIsVisible, "renderers": panes.map(\.renderDescription),
                "running": panes.filter(\.hasActiveProcess).count, "scrollback": configuration.preferences.scrollback,
                "receivedBytes": panes.map(\.receivedBytes)]
    }
    #endif
}
