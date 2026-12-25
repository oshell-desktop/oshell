// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit

/// Set Space membership before AppKit orders an auxiliary window on screen,
/// and coordinate modal/sheet/modeless presentation so rapid clicks or async
/// events can never stack conflicting popups and deadlock hit-testing.
enum PopupPresentation {
    private static var modalStack = [NSWindow]()
    private static var topLevelGuardDepth = 0
    private static var deferredQueue = [() -> Void]()
    private static var deferredDrainTimer: Timer?

    static var currentModalWindow: NSWindow? {
        if let active = NSApp.modalWindow { return active }
        return modalStack.last
    }
    static var hasActiveModal: Bool { !modalStack.isEmpty || NSApp.modalWindow != nil }
    static func hasActiveSheet(in window: NSWindow? = nil) -> Bool {
        if window?.attachedSheet != nil { return true }
        return NSApp.windows.contains { $0.attachedSheet != nil }
    }
    static func isManagedModal(_ window: NSWindow) -> Bool {
        modalStack.contains(where: { $0 === window }) || NSApp.modalWindow === window
    }
    static func blocksTopLevelPresentation(over owner: NSWindow? = nil) -> Bool {
        hasActiveModal || hasActiveSheet(in: owner) || topLevelGuardDepth > 0
    }
    static func focusActiveModal() {
        if let modal = currentModalWindow, modal.isVisible {
            if modal.isMiniaturized { modal.deminiaturize(nil) }
            modal.makeKeyAndOrderFront(nil)
            return
        }
        if let host = NSApp.windows.first(where: { $0.attachedSheet != nil }) {
            host.makeKeyAndOrderFront(nil)
            host.attachedSheet?.makeKeyAndOrderFront(nil)
        }
    }
    @discardableResult static func performTopLevelModal(over owner: NSWindow? = nil, _ action: () -> Void) -> Bool {
        guard !blocksTopLevelPresentation(over: owner) else {
            focusActiveModal()
            return false
        }
        topLevelGuardDepth += 1
        defer {
            topLevelGuardDepth -= 1
            if topLevelGuardDepth == 0 && !hasActiveModal { scheduleDeferredDrain() }
        }
        action()
        return true
    }
    /// 将后台异步弹窗（如主机密钥变化提示、后台连接错误）排队到当前模态弹窗与表单结束后执行，
    /// 避免在用户操作设置或会话编辑时异步弹框叠加导致失焦锁死。
    static func enqueueTopLevelModal(over owner: NSWindow? = nil, _ action: @escaping () -> Void) {
        if !blocksTopLevelPresentation(over: owner) {
            performTopLevelModal(over: owner, action)
            return
        }
        deferredQueue.append {
            performTopLevelModal(over: owner, action)
        }
        scheduleDeferredDrain()
    }
    private static func scheduleDeferredDrain() {
        guard !deferredQueue.isEmpty else { deferredDrainTimer?.invalidate(); deferredDrainTimer = nil; return }
        guard deferredDrainTimer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { _ in drainDeferredQueue() }
        deferredDrainTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
    }
    private static func drainDeferredQueue() {
        guard !deferredQueue.isEmpty else { deferredDrainTimer?.invalidate(); deferredDrainTimer = nil; return }
        guard !blocksTopLevelPresentation(over: nil) else { return }
        deferredDrainTimer?.invalidate(); deferredDrainTimer = nil
        let next = deferredQueue.removeFirst()
        next()
        if !deferredQueue.isEmpty { scheduleDeferredDrain() }
    }
    static func withModalSession<T>(window: NSWindow, _ body: () -> T) -> T {
        modalStack.append(window)
        defer {
            if let index = modalStack.lastIndex(where: { $0 === window }) {
                modalStack.remove(at: index)
            }
            detach(window)
            if let parentModal = modalStack.last, parentModal.isVisible {
                if parentModal.isMiniaturized { parentModal.deminiaturize(nil) }
                parentModal.makeKeyAndOrderFront(nil)
            } else if modalStack.isEmpty {
                scheduleDeferredDrain()
            }
        }
        return body()
    }
    static func owner(excluding window: NSWindow) -> NSWindow? {
        func eligible(_ candidate: NSWindow) -> Bool {
            candidate !== window && candidate.isVisible && !(candidate is NSColorPanel) && !isDescendant(candidate, of: window)
        }
        if let foreground = [modalStack.last, NSApp.modalWindow, NSApp.keyWindow].compactMap({ $0 }).first(where: eligible) { return foreground }
        // During app/window activation AppKit can temporarily report no key/main
        // window. Preserve the frontmost app-owned popup/workspace as the owner.
        if let ordered = NSApp.orderedWindows.first(where: { ($0 is PopupWindow || $0 is WorkspaceWindow) && eligible($0) }) { return ordered }
        return NSApp.mainWindow.flatMap { eligible($0) ? $0 : nil }
    }
    private static func isDescendant(_ candidate: NSWindow, of window: NSWindow) -> Bool {
        var parent = candidate.parent
        while let current = parent { if current === window { return true }; parent = current.parent }
        return false
    }
    /// Keep native controls and custom drawing in the same appearance domain,
    /// including an already-open color panel during a settings preview.
    static func applyAppearance(_ appearance: NSAppearance?, to window: NSWindow) {
        window.appearance = (window.windowController as? WorkspaceController)?.localTerminalAppearance ?? appearance
        func redraw(_ view: NSView) {
            if let editor = view as? CommandTextView { editor.applyVisualTheme() }
            if let scroll = view as? NSScrollView, scroll.documentView is NSTableView || scroll.documentView is CommandTextView {
                WorkspaceThemeChrome.styleEmbeddedScroll(scroll)
            }
            view.needsDisplay = true
            view.subviews.forEach(redraw)
        }
        if let content = window.contentView { redraw(content) }
        for child in window.childWindows ?? [] { applyAppearance(appearance, to: child) }
    }
    static func prepare(_ window: NSWindow, over owner: NSWindow?) {
        let terminalOwner = (owner?.windowController as? WorkspaceController)?.isLocalTerminalWindow == true
        let appearance = terminalOwner ? ApplicationAppearance.appearance : (owner?.appearance ?? ApplicationAppearance.appearance)
        WorkspaceThemeChrome.applyWindowChrome(to: window)
        applyAppearance(appearance, to: window)
        window.collectionBehavior.subtract([.fullScreenPrimary, .fullScreenNone, .canJoinAllSpaces])
        window.collectionBehavior.formUnion([.fullScreenAuxiliary, .moveToActiveSpace])
        let attachesToOwner = (window as? PopupWindow)?.attachesToOwner ?? true
        if !attachesToOwner { window.parent?.removeChildWindow(window) }
        guard let owner, owner !== window, !isDescendant(owner, of: window) else { return }
        let reposition = (!window.isVisible && !window.isMiniaturized) || (attachesToOwner && window.parent !== owner)
        if window.parent !== owner { window.parent?.removeChildWindow(window) }
        if reposition {
            // Fixed-size settings/alerts can be larger than the invoking window.
            // Fit the screen, not the parent, so their controls are not clipped.
            let area = (owner.screen?.visibleFrame ?? owner.frame).insetBy(dx: 12, dy: 12)
            var size = window.frame.size
            if window.styleMask.contains(.resizable) {
                size.width = min(size.width, area.width); size.height = min(size.height, area.height)
            }
            let x = max(area.minX, min(owner.frame.midX - size.width / 2, area.maxX - size.width))
            let y = max(area.minY, min(owner.frame.midY - size.height / 2, area.maxY - size.height))
            window.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size).integral, display: false)
        }
        if attachesToOwner && window.parent !== owner { owner.addChildWindow(window, ordered: .above) }
    }
    static func detach(_ window: NSWindow) {
        for child in window.childWindows ?? [] where child is NSColorPanel {
            child.orderOut(nil); window.removeChildWindow(child)
        }
        window.parent?.removeChildWindow(window)
    }
}

extension NSSavePanel {
    func runPopupModal() -> NSApplication.ModalResponse {
        let owner = PopupPresentation.owner(excluding: self)
        return PopupPresentation.withModalSession(window: self) {
            PopupPresentation.prepare(self, over: owner)
            defer { orderOut(nil) }
            return runModal()
        }
    }
}

final class PopupColorWell: NSColorWell {
    override func activate(_ exclusive: Bool) {
        let panel = NSColorPanel.shared
        PopupPresentation.prepare(panel, over: window)
        super.activate(exclusive)
    }
}

/// Root surface for auxiliary PopupWindows that tracks the active WorkspaceVisualTheme automatically.
final class PopupRootSurfaceView: InterfaceSurfaceView {
    private var themeObserver: NSObjectProtocol?
    override init(frame: NSRect) {
        super.init(frame: frame)
        refreshThemeSurface()
        themeObserver = NotificationCenter.default.addObserver(forName: WorkspaceVisualThemePreferences.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.refreshThemeSurface()
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) } }
    func refreshThemeSurface() {
        surfaceColor = WorkspaceVisualThemePreferences.current.dynamicPopupSurface
        needsDisplay = true
    }
}

/// Non-interactive visual cap rendered over native NSAlert action buttons so primary (#34D399 + #091510 ink),
/// destructive (#F06A6A), and secondary (#1C222B) buttons retain 100% consistent Carbon Signal contrast even when unfocused.
private final class ThemedAlertButtonCapView: NSView {
    enum Role { case primary, secondary, destructive }
    var role: Role
    private weak var hostButton: NSButton?
    private var observations = [NSKeyValueObservation]()

    init(button: NSButton, role: Role) {
        self.hostButton = button
        self.role = role
        super.init(frame: button.bounds)
        identifier = .init("oshell.alert.buttonCap")
        autoresizingMask = [.width, .height]
        wantsLayer = true
        observations = [
            button.observe(\.title, options: [.new]) { [weak self] _, _ in self?.needsDisplay = true },
            button.observe(\.isEnabled, options: [.new]) { [weak self] _, _ in self?.needsDisplay = true },
            button.observe(\.cell?.isHighlighted, options: [.new]) { [weak self] _, _ in self?.needsDisplay = true }
        ]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic, let button = hostButton else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // Mask out native NSAlert glass/shadow bezel cleanly against the alert's popup surface
        (theme.popupWindowSurface(dark: dark) ?? .windowBackgroundColor).setFill()
        bounds.fill()

        let align = button.alignmentRect(forFrame: bounds)
        let rawRect = align.width > 8 && align.height > 8 ? align.insetBy(dx: 0, dy: -2) : bounds.insetBy(dx: 3, dy: 2)
        let rect = rawRect.intersection(bounds.insetBy(dx: 0.5, dy: 0.5))
        guard rect.width > 6, rect.height > 6 else { return }

        let enabled = button.isEnabled
        let highlighted = button.isHighlighted
        let fill: NSColor
        let fg: NSColor
        let borderColor: NSColor?
        let fontWeight: NSFont.Weight

        switch role {
        case .primary:
            let base = theme.primaryActionFill(dark: dark)
            if !enabled {
                fill = (theme.elevatedControlSurface(dark: dark) ?? .quaternaryLabelColor).withAlphaComponent(0.65)
                fg = theme.secondaryTextColor(dark: dark).withAlphaComponent(0.55)
                borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.08)
            } else {
                fill = highlighted ? (base.blended(withFraction: 0.18, of: .black) ?? base) : base
                fg = theme.accentForegroundColor(dark: dark)
                borderColor = NSColor.white.withAlphaComponent(dark ? 0.18 : 0.22)
            }
            fontWeight = .semibold
        case .destructive:
            let base = theme.statusErrorColor(dark: dark)
            if !enabled {
                fill = (theme.elevatedControlSurface(dark: dark) ?? .quaternaryLabelColor).withAlphaComponent(0.65)
                fg = theme.secondaryTextColor(dark: dark).withAlphaComponent(0.55)
                borderColor = nil
            } else {
                fill = highlighted ? (base.blended(withFraction: 0.18, of: .black) ?? base) : base
                fg = .white
                borderColor = NSColor.white.withAlphaComponent(0.18)
            }
            fontWeight = .semibold
        case .secondary:
            let base = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
            if !enabled {
                fill = base.withAlphaComponent(0.45)
                fg = theme.secondaryTextColor(dark: dark).withAlphaComponent(0.5)
            } else {
                fill = highlighted ? (base.blended(withFraction: 0.16, of: theme.accentColor) ?? base) : base
                fg = theme.primaryTextColor(dark: dark)
            }
            borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.12 : 0.12)
            fontWeight = .regular
        }

        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        fill.setFill(); path.fill()
        if let borderColor {
            borderColor.setStroke(); path.lineWidth = 1; path.stroke()
        }

        let labelFont = NSFont.systemFont(ofSize: 12.5, weight: fontWeight)
        let size = (button.title as NSString).size(withAttributes: [.font: labelFont])
        let textRect = NSRect(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2,
            width: ceil(size.width) + 2,
            height: ceil(size.height)
        )
        (button.title as NSString).draw(in: textRect, withAttributes: [.font: labelFont, .foregroundColor: fg])
    }
}

enum WorkspaceThemeChrome {
    static func styleEmbeddedScroll(_ scroll: NSScrollView) {
        let theme = WorkspaceVisualThemePreferences.current
        guard scroll.documentView is NSTableView || scroll.documentView is CommandTextView else { return }
        let dark = scroll.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if theme == .classic {
            if scroll.wantsLayer, scroll.layer?.borderWidth == 1 {
                scroll.layer?.borderWidth = 0
            }
            if let table = scroll.documentView as? NSTableView, !(table is NSOutlineView) {
                table.usesAlternatingRowBackgroundColors = true
                table.backgroundColor = .controlBackgroundColor
            }
        } else {
            scroll.borderType = .noBorder
            scroll.autohidesScrollers = true
            scroll.wantsLayer = true
            scroll.layer?.cornerRadius = 8
            scroll.drawsBackground = false
            scroll.contentView.drawsBackground = true
            scroll.contentView.backgroundColor = theme.dynamicInsetWellSurface
            scroll.layer?.borderWidth = 1
            scroll.layer?.borderColor = theme.dividerColor(dark: dark).cgColor
            if let table = scroll.documentView as? NSTableView {
                table.usesAlternatingRowBackgroundColors = false
                table.backgroundColor = theme.dynamicInsetWellSurface
            }
        }
    }

    static func applyWindowChrome(to window: NSWindow) {
        guard !(window is NSColorPanel), !(window is NSSavePanel) else { return }
        let theme = WorkspaceVisualThemePreferences.current
        if window is PopupWindow {
            window.titlebarAppearsTransparent = theme != .classic
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = theme.dynamicPopupSurface
            if let surface = window.contentView as? PopupRootSurfaceView {
                surface.refreshThemeSurface()
            } else if let surface = window.contentView as? InterfaceSurfaceView {
                surface.surfaceColor = theme.dynamicPopupSurface
            }
        }
    }

    static func styleAlert(_ alert: PopupAlert) {
        let theme = WorkspaceVisualThemePreferences.current
        let modalWindow = alert.window
        guard theme != .classic else { return }
        modalWindow.titlebarAppearsTransparent = true
        modalWindow.isOpaque = true
        modalWindow.backgroundColor = theme.dynamicPopupSurface

        let accessory = alert.accessoryView

        // Suppress macOS Tahoe Liquid Glass / NSVisualEffectView white backdrop layers and install an opaque PopupRootSurfaceView.
        func ensureOpaqueSurface(in container: NSView) {
            let surfaceID = NSUserInterfaceItemIdentifier("oshell.alert.surface")
            if let existing = container.subviews.first(where: { $0.identifier == surfaceID }) as? PopupRootSurfaceView {
                existing.frame = container.bounds
                existing.refreshThemeSurface()
            } else {
                let bg = PopupRootSurfaceView(frame: container.bounds)
                bg.identifier = surfaceID
                bg.autoresizingMask = [.width, .height]
                container.addSubview(bg, positioned: .below, relativeTo: container.subviews.first)
            }
        }

        func stripAlertGlass(_ view: NSView) {
            if let accessory, view === accessory || view.isDescendant(of: accessory) { return }
            if view is PopupRootSurfaceView { return }
            let cls = NSStringFromClass(type(of: view))
            let isMaterialView = (view is NSVisualEffectView) || cls.contains("Glass") || cls.contains("Backdrop") || cls.contains("VisualEffect")
            if isMaterialView {
                if let effect = view as? NSVisualEffectView {
                    effect.state = .inactive
                }
                if view.subviews.isEmpty {
                    view.isHidden = true
                    return
                } else {
                    view.layer?.sublayers?.forEach { sub in
                        let subCls = NSStringFromClass(type(of: sub))
                        if subCls.contains("Backdrop") || subCls.contains("Chameleon") || subCls.contains("Material") {
                            sub.isHidden = true
                        }
                    }
                    ensureOpaqueSurface(in: view)
                }
            }
            for child in Array(view.subviews) {
                stripAlertGlass(child)
            }
        }

        if let frameView = modalWindow.contentView?.superview {
            stripAlertGlass(frameView)
        }
        if let contentView = modalWindow.contentView {
            stripAlertGlass(contentView)
            ensureOpaqueSurface(in: contentView)
        }

        func tintEmbeddedContent(_ view: NSView) {
            if let surface = view as? InterfaceSurfaceView, !(surface is AppCard), !(surface is PopupRootSurfaceView) {
                surface.surfaceColor = theme.dynamicPopupSurface
            }
            if let scroll = view as? NSScrollView {
                styleEmbeddedScroll(scroll)
            }
            if let editor = view as? CommandTextView {
                editor.applyVisualTheme()
            }
            view.subviews.forEach(tintEmbeddedContent)
        }
        if let contentView = modalWindow.contentView {
            tintEmbeddedContent(contentView)
        }

        // Style alert action buttons with crisp Carbon Signal caps: Signal Green primary, Coral Red destructive, Elevated Carbon secondary.
        let destructivePrefixes = ["删除", "清除", "移除", "关闭会话"]
        let passiveTitles: Set<String> = ["取消", "关闭", "稍后处理"]
        let capID = NSUserInterfaceItemIdentifier("oshell.alert.buttonCap")
        for (index, button) in alert.buttons.enumerated() {
            let text = button.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let role: ThemedAlertButtonCapView.Role
            if destructivePrefixes.contains(where: { text.hasPrefix($0) }) {
                button.hasDestructiveAction = true
                role = .destructive
            } else if index == 0, !passiveTitles.contains(text) {
                role = .primary
            } else {
                role = .secondary
            }
            if let existing = button.subviews.first(where: { $0.identifier == capID }) as? ThemedAlertButtonCapView {
                existing.role = role
                existing.frame = button.bounds
                existing.needsDisplay = true
            } else {
                button.addSubview(ThemedAlertButtonCapView(button: button, role: role))
            }
        }
    }
}

/// Marks an auxiliary window. Esc never closes the main terminal window.
final class PopupWindow: NSWindow {
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        contentView = PopupRootSurfaceView(frame: NSRect(origin: .zero, size: contentRect.size))
        titlebarSeparatorStyle = .none
        WorkspaceThemeChrome.applyWindowChrome(to: self)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        WorkspaceWindow.constrainMultiMonitorFrame(frameRect, for: self) {
            super.constrainFrameRect($0, to: screen)
        }
    }
    // Modeless file browsers share the current Space but must not remain above
    // their workspace. Dialogs retain the default child-window behavior.
    var attachesToOwner = true
    func present(over owner: NSWindow) {
        if PopupPresentation.hasActiveModal, !PopupPresentation.isManagedModal(self) {
            PopupPresentation.focusActiveModal()
            return
        }
        PopupPresentation.prepare(self, over: owner)
        if isMiniaturized { deminiaturize(nil) }
        makeKeyAndOrderFront(nil)
    }
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        PopupPresentation.detach(self)
    }
    override func close() {
        super.close()
        PopupPresentation.detach(self)
    }
    override func makeKeyAndOrderFront(_ sender: Any?) {
        if PopupPresentation.hasActiveModal, !PopupPresentation.isManagedModal(self) {
            PopupPresentation.focusActiveModal()
            return
        }
        if parent == nil { PopupPresentation.prepare(self, over: PopupPresentation.owner(excluding: self)) }
        super.makeKeyAndOrderFront(sender)
    }
    var onFind: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if PopupKeyboard.closeAuxiliaryWindow(with: event, in: self) { return true }
        if attachedSheet == nil, NSApp.modalWindow == nil,
           ShortcutRuntime.matches(.find, event: event), let onFind { onFind(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// All app-owned modal alerts use the same cancellation path, including when
/// an editable text view would normally consume Esc for completion.
final class PopupAlert: NSAlert {
    private var explicitDismissal = false
    static func terminalOperation() -> PopupAlert {
        let alert = PopupAlert()
        alert.explicitDismissal = true
        return alert
    }
    func prepareForPresentation() {
        if let view = accessoryView { accessoryView = AppUI.formCard(view) }
        let activeTheme = WorkspaceVisualThemePreferences.current
        if activeTheme != .classic {
            icon = WorkspaceThemeIcon.image(for: activeTheme, localTerminal: false, size: 128)
        } else if let url = Bundle.main.url(forResource: "OShell", withExtension: "icns"), let bundledIcon = NSImage(contentsOf: url) {
            icon = bundledIcon
        }
        let cancel = buttons.first { $0.title == "取消" }
        cancel?.keyEquivalent = explicitDismissal ? "" : "\u{1b}"
        cancel?.keyEquivalentModifierMask = []
        let modalWindow = window
        let owner = PopupPresentation.owner(excluding: modalWindow)
        layout()
        PopupPresentation.prepare(modalWindow, over: owner)
        WorkspaceThemeChrome.styleAlert(self)
    }

    @discardableResult override func runModal() -> NSApplication.ModalResponse {
        #if OSHELL_TEST_HARNESS
        if (AppTestHarness.background || AppTestHarness.interceptModals), let present = AppTestHarness.presentAlert { return present(self) }
        #endif
        prepareForPresentation()
        PopupKeyboard.install()
        let cancel = buttons.first { $0.title == "取消" }
        let modalWindow = window
        let explicit = explicitDismissal
        return PopupPresentation.withModalSession(window: modalWindow) {
            let token = PopupKeyboard.register(window: modalWindow) { [weak cancel] in
                if explicit { return }
                if let cancel { cancel.performClick(nil) }
                else { NSApp.abortModal() } // Never activate a sole affirmative button.
            }
            defer {
                PopupKeyboard.unregister(window: modalWindow, token: token)
                modalWindow.orderOut(nil)
            }
            return super.runModal()
        }
    }
}

enum PopupKeyboard {
    private static var monitor: Any?
    private static var observers = [NSObjectProtocol]()
    private static var trackingMenus = Set<ObjectIdentifier>()
    private static var alerts = [ObjectIdentifier: (UUID, () -> Void)]()

    static func isEscape(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        keyCode == 53 && modifiers.intersection([.command, .option, .control, .shift]).isEmpty
    }
    static func install() {
        guard monitor == nil else { return }
        // Let Esc dismiss a currently tracking menu before its containing window.
        observers.append(NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            if let menu = note.object as? NSMenu { trackingMenus.insert(ObjectIdentifier(menu)) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { note in
            if let menu = note.object as? NSMenu { trackingMenus.remove(ObjectIdentifier(menu)) }
        })
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = event.window ?? NSApp.keyWindow, window === NSApp.keyWindow else { return event }
            if let recorder = ShortcutRecorder.active, recorder.window === window, recorder.isRecording { return event }
            if closeAuxiliaryWindow(with: event, in: window) { return nil }
            if selectAllPassword(with: event, in: window) { return nil }
            guard isEscape(keyCode: event.keyCode, modifiers: event.modifierFlags) else { return event }
            return dismiss(window: window) ? nil : event
        }
    }
    /// Intercept before the workspace's Cmd+W / Shift+Cmd+W menu actions can close an SSH pane or background main window.
    @discardableResult static func closeAuxiliaryWindow(with event: NSEvent, in window: NSWindow) -> Bool {
        guard event.type == .keyDown, trackingMenus.isEmpty, window.attachedSheet == nil,
              event.charactersIgnoringModifiers?.lowercased() == "w" else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isCloseShortcut = modifiers == .command || modifiers == [.command, .shift]
        guard isCloseShortcut else { return false }
        if (window.isKeyWindow || event.windowNumber == window.windowNumber || !NSApp.isActive),
           NSApp.modalWindow === window, alerts[ObjectIdentifier(window)] != nil, modifiers == .command {
            return dismiss(window: window)
        }
        if let panel = window as? NSColorPanel, (window.isKeyWindow || event.windowNumber == window.windowNumber || !NSApp.isActive) {
            panel.orderOut(nil); PopupPresentation.detach(panel)
            return true
        }
        guard (window.isKeyWindow || event.windowNumber == window.windowNumber || !NSApp.isActive),
              window is PopupWindow, NSApp.modalWindow == nil else { return false }
        window.performClose(nil)
        return true // Also consume the shortcut when a transfer-close prompt is cancelled.
    }
    /// Ctrl+A is a convenience alias only for active password editors. Keep
    /// Emacs/readline Ctrl+A behavior in terminals and other text inputs.
    @discardableResult static func selectAllPassword(with event: NSEvent, in window: NSWindow) -> Bool {
        guard event.type == .keyDown, event.keyCode == 0,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == .control,
              trackingMenus.isEmpty,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, !editor.hasMarkedText(),
              let field = editor.delegate as? NSTextField, field is NSSecureTextField || field is RevealedPasswordTextField,
              field.isEnabled, field.isEditable, field.currentEditor() === editor else { return false }
        editor.selectAll(nil)
        return true
    }
    static func register(window: NSWindow, cancellation: @escaping () -> Void) -> UUID {
        let token = UUID(); alerts[ObjectIdentifier(window)] = (token, cancellation); return token
    }
    static func unregister(window: NSWindow, token: UUID) {
        let id = ObjectIdentifier(window)
        if alerts[id]?.0 == token { alerts.removeValue(forKey: id) }
    }
    @discardableResult static func dismiss(window: NSWindow) -> Bool {
        guard trackingMenus.isEmpty, window.attachedSheet == nil else { return false }
        // The shared color panel can be key while an alert remains modal.
        if let panel = window as? NSColorPanel { panel.orderOut(nil); PopupPresentation.detach(panel); return true }
        if let modal = NSApp.modalWindow, modal !== window { return false }
        if let handled = (window.windowController as? SessionManager)?.inlineRenameEscape() { return handled }
        if let cancellation = alerts[ObjectIdentifier(window)]?.1 { cancellation(); return true }
        if let panel = window as? NSSavePanel { panel.cancel(nil); return true }
        if window.windowController is RemoteFileWindow {
            if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
            window.performMiniaturize(nil)
            return true
        }
        if window is PopupWindow { window.performClose(nil); return true }
        return false
    }
}
