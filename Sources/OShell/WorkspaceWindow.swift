// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore
#if canImport(os)
import os
#endif

/// Keep tab navigation out of the PTY, including while xterm owns keyboard focus.
final class WorkspaceWindow: NSWindow {
    private var consumesTitlebarMouseUp = false
    private var nativeTrafficLightX = [NSWindow.ButtonType: CGFloat]()

    /// Vertically centers the 3 macOS window traffic lights inside the 40pt fused header bar
    /// when a minimalist workspace theme enables `.fullSizeContentView`.
    func alignFusedTrafficLights() {
        guard styleMask.contains(.fullSizeContentView), !styleMask.contains(.fullScreen),
              let controller = windowController as? WorkspaceController,
              !controller.isLocalTerminalWindow, !controller.isFocusFullscreen else { return }
        let xPositions: [(NSWindow.ButtonType, CGFloat)] = [
            (.closeButton, 14),
            (.miniaturizeButton, 34),
            (.zoomButton, 54)
        ]
        let targetMidYInWindow = frame.height - ModernHeaderToolbarView.barHeight / 2
        for (type, targetX) in xPositions {
            guard let button = standardWindowButton(type), !button.isHidden,
                  let container = button.superview else { continue }
            if nativeTrafficLightX[type] == nil {
                nativeTrafficLightX[type] = button.frame.origin.x
            }
            let currentMidYInWindow = button.convert(button.bounds, to: nil).midY
            let targetPt = container.convert(NSPoint(x: 0, y: targetMidYInWindow), from: nil)
            let currentPt = container.convert(NSPoint(x: 0, y: currentMidYInWindow), from: nil)
            let rawY = button.frame.origin.y + (targetPt.y - currentPt.y)
            let clampedY = min(max(0, round(rawY)), max(0, container.bounds.height - button.frame.height))
            let nextOrigin = NSPoint(x: targetX, y: clampedY)
            if button.frame.origin != nextOrigin {
                button.setFrameOrigin(nextOrigin)
            }
        }
    }

    /// Restores standard macOS titlebar traffic-light positions when switching back to Classic theme.
    func restoreNativeTrafficLights() {
        guard !styleMask.contains(.fullSizeContentView), !styleMask.contains(.fullScreen) else { return }
        let fallbackX: [(NSWindow.ButtonType, CGFloat)] = [
            (.closeButton, 7),
            (.miniaturizeButton, 27),
            (.zoomButton, 47)
        ]
        for (type, defaultX) in fallbackX {
            guard let button = standardWindowButton(type), let container = button.superview else { continue }
            let x = nativeTrafficLightX[type] ?? defaultX
            let y = max(0, round((container.bounds.height - button.frame.height) / 2))
            let origin = NSPoint(x: x, y: y)
            if button.frame.origin != origin {
                button.setFrameOrigin(origin)
            }
            container.needsLayout = true
        }
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        let sizeChanged = frame.size != frameRect.size
        super.setFrame(frameRect, display: flag)
        if sizeChanged {
            alignFusedTrafficLights()
        }
    }

    static func constrainMultiMonitorFrame(
        _ frameRect: NSRect,
        for window: NSWindow,
        fallback: (NSRect) -> NSRect
    ) -> NSRect {
        let screens = NSScreen.screens
        guard screens.count > 1, !window.styleMask.contains(.fullScreen) else {
            return fallback(frameRect)
        }
        // Prevent AppKit from snapping X/Y or shrinking a wide/tall window when
        // straddling or crossing between monitors of different dimensions,
        // orientations, or DPI (e.g. 2560×1440 @ 2x <-> 1440×2560 @ 1x).
        let headerH = window.styleMask.contains(.fullSizeContentView) ? ModernHeaderToolbarView.barHeight : 28
        let headerRect = NSRect(x: frameRect.minX, y: frameRect.maxY - headerH, width: frameRect.width, height: headerH)
        let overlapping = screens.filter { !$0.frame.intersection(frameRect).isNull }
        guard !overlapping.isEmpty else {
            return fallback(frameRect)
        }
        let dragging = (NSEvent.pressedMouseButtons & 1) != 0
        let reachableOnAnyScreen = screens.contains { candidate in
            let inter = candidate.visibleFrame.intersection(headerRect)
            return !inter.isNull && inter.width >= min(64, frameRect.width) && inter.height >= min(28, headerH)
        }
        guard dragging || reachableOnAnyScreen else {
            return fallback(frameRect)
        }
        var result = frameRect
        let horizontalHeaderScreens = screens.filter {
            frameRect.maxX > $0.frame.minX && frameRect.minX < $0.frame.maxX
        }
        let ceilingScreens = horizontalHeaderScreens.isEmpty ? overlapping : horizontalHeaderScreens
        if let maxCeiling = ceilingScreens.map(\.visibleFrame.maxY).max(), result.maxY > maxCeiling {
            result.origin.y = maxCeiling - result.height
        }
        return result
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        Self.constrainMultiMonitorFrame(frameRect, for: self) {
            super.constrainFrameRect($0, to: screen)
        }
    }

    /// The transparent native title bar must behave the same over its label
    /// and its empty background. Keep buttons and the content area native.
    func isTitlebarZoomEvent(_ event: NSEvent) -> Bool {
        guard event.type == .leftMouseDown, event.clickCount == 2,
              event.windowNumber == windowNumber,
              event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty,
              styleMask.contains(.titled), styleMask.contains(.resizable),
              !styleMask.contains(.fullScreen),
              attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        let point = event.locationInWindow
        let hittingTrafficLight = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains { type in
            guard let button = standardWindowButton(type), !button.isHidden else { return false }
            return button.convert(button.bounds, to: nil).insetBy(dx: -2, dy: -2).contains(point)
        }
        guard !hittingTrafficLight else { return false }
        if styleMask.contains(.fullSizeContentView) {
            guard let controller = windowController as? WorkspaceController,
                  let modern = controller.modernHeaderBar, !modern.isHidden else { return false }
            return modern.isDraggableBackgroundHit(at: point)
        }
        let localFrame = NSRect(origin: .zero, size: frame.size)
        let content = contentRect(forFrameRect: localFrame)
        return point.x >= 0 && point.x < localFrame.width
            && point.y >= content.maxY && point.y < localFrame.maxY
    }

    override func toggleFullScreen(_ sender: Any?) {
        // The green-button path must prepare before AppKit snapshots the window
        // frame, just like the dedicated focus action does before calling here.
        if !styleMask.contains(.fullScreen) {
            (windowController as? WorkspaceController)?.prepareFullscreenWindow()
        }
        super.toggleFullScreen(sender)
    }
    #if canImport(os)
    private static let traceInputLatency = ProcessInfo.processInfo.environment["OSHELL_INPUT_LATENCY"] == "1"
    private static let latencyLog = OSLog(subsystem: "app.oshell", category: "InputLatency")
    private var lastKeyActivation = ProcessInfo.processInfo.systemUptime
    override func becomeKey() {
        #if canImport(os)
        lastKeyActivation = ProcessInfo.processInfo.systemUptime
        #endif
        super.becomeKey()
        alignFusedTrafficLights()
    }
    #endif
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if let terminal = responder as? OShellTerminal {
            // Reject stale key-view targets before AppKit resigns the current
            // responder. Rejecting only in becomeFirstResponder is too late.
            guard terminal.window === self, !terminal.isHiddenOrHasHiddenAncestor,
                  terminal.owner?.isShutdown == false else { return false }
        }
        return super.makeFirstResponder(responder)
    }
    private func navigate(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, isKeyWindow, attachedSheet == nil, NSApp.modalWindow == nil,
              let workspace = windowController as? WorkspaceController else { return false }
        let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
        if event.keyCode == 53, flags.isEmpty {
            if let editor = firstResponder as? NSTextView, editor.hasMarkedText() { return false }
            if let terminal = firstResponder as? OShellTerminal, terminal.hasMarkedText() { return false }
        }
        if event.keyCode == 53, flags.isEmpty, let pane = workspace.selectedTab?.activePane, !pane.searchPanel.isHidden,
           firstResponder === pane.terminal || pane.searchPanel.ownsKeyboardFocus {
            if let editor = firstResponder as? NSTextView, editor.hasMarkedText() { return false }
            pane.searchPanel.hide(); return true
        }
        let shortcut = KeyboardShortcut(event: event)
        guard workspace.canUseTerminalWindow, shortcut.isValid else { return false }
        let configured = SessionSidebarPreferences.shortcuts(workspace.configuration.preferences.keyboardShortcuts).action(for: shortcut)
        if workspace.handleLocalShellShortcut(event, configured: configured) { return true }
        if !workspace.isLocalTerminalWindow, configured == nil, shortcut == AgentShortcut.binding {
            if !event.isARepeat { workspace.toggleAIAssistant() }; return true
        }
        if !workspace.isLocalTerminalWindow, shortcut == WorkspaceController.deepFocusShortcut, configured == nil {
            if !event.isARepeat { workspace.toggleDeepFocus() }
            return true
        }
        guard let action = configured else { return false }
        if [.focusFullscreen, .sessionSidebar].contains(action) && event.isARepeat { return true }
        return workspace.dispatchShortcut(action)
    }
    override func cancelOperation(_ sender: Any?) {
        // Text controls can forward Esc along the responder chain. Do not let
        // NSWindow's native fullscreen cancellation exit focus mode either.
        if let workspace = windowController as? WorkspaceController,
           workspace.isFocusFullscreen || workspace.focusFullscreenRequested { return }
        super.cancelOperation(sender)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isKeyWindow, NSApp.modalWindow == nil, attachedSheet == nil,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           let pane = (windowController as? WorkspaceController)?.selectedTab?.activePane,
           let op = AgentCoordinator.shared.current(pane.id), op.state == "pending_approval" {
            if [36, 76].contains(event.keyCode) { AgentCoordinator.shared.approve(op.id, allow: true); return true }
            if event.keyCode == 53 || event.charactersIgnoringModifiers == "." { AgentCoordinator.shared.approve(op.id, allow: false); return true }
        }
        return navigate(event) || super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseUp, consumesTitlebarMouseUp {
            consumesTitlebarMouseUp = false
            return
        }
        if event.type == .leftMouseDown {
            consumesTitlebarMouseUp = false
            if isTitlebarZoomEvent(event) {
                consumesTitlebarMouseUp = true
                performZoom(nil)
                return
            }
        }
        #if canImport(os)
        let began = Self.traceInputLatency && event.type == .keyDown ? ProcessInfo.processInfo.systemUptime : nil
        defer {
            if let began {
                let dispatched = (ProcessInfo.processInfo.systemUptime - began) * 1000
                let queued = max(0, began - event.timestamp) * 1000
                if max(queued, dispatched) >= 50 {
                    // Durations only: never key codes, text, hostnames or credentials.
                    os_log("input latency queued_ms=%{public}.2f dispatch_ms=%{public}.2f since_activation_ms=%{public}.2f", log: Self.latencyLog, type: .info, queued, dispatched, (began - lastKeyActivation) * 1000)
                }
            }
        }
        #endif
        if navigate(event) { return }
        super.sendEvent(event)
    }
}

extension WorkspaceController {
    /// Called by the active window after modal/security checks. Kept separate so
    /// session preservation can also be exercised without desktop activation.
    @discardableResult func handleLocalShellShortcut(_ event: NSEvent, configured: ShortcutAction?) -> Bool {
        guard canUseTerminalWindow, configured == nil, event.type == .keyDown,
              KeyboardShortcut(event: event) == TerminalPane.localShellShortcut,
              window?.firstResponder is OShellTerminal else { return false }
        if !event.isARepeat { newLocal() }
        return true
    }
}
