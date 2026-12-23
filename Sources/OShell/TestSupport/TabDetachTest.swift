// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit
import OShellCore

enum TabDetachTest {
    // A window can become key briefly on the wrong Space during an animation.
    // Wait for the selected window and its terminal to stay active together.
    @MainActor private static func stableFocus(_ target: WorkspaceController, awayFrom other: NSWindow) async -> Bool {
        guard let window = target.window, let terminal = target.selectedTab?.activePane.terminal else { return false }
        var consecutive = 0
        for _ in 0..<80 {
            try? await Task.sleep(for: .milliseconds(100))
            let focused = !target.fullscreenTransitionInProgress && window.isOnActiveSpace && !other.isOnActiveSpace &&
                window.isKeyWindow && window.isMainWindow && target.windowCoordinator?.active === target &&
                window.firstResponder === terminal && terminal.window === window
            consecutive = focused ? consecutive + 1 : 0
            if consecutive >= 10 { return true }
        }
        print("Window selection timed out", "active:", NSApp.isActive,
              "spaces:", window.isOnActiveSpace, other.isOnActiveSpace,
              "fullscreen:", window.styleMask.contains(.fullScreen), other.styleMask.contains(.fullScreen),
              "key/main:", window.isKeyWindow, window.isMainWindow,
              "coordinator:", target.windowCoordinator?.active === target,
              "responder:", window.firstResponder === terminal, "attached:", terminal.window === window)
        return false
    }

    static func runFullscreen(_ source: WorkspaceController) {
        Task { @MainActor in
            let windows = source.windowCoordinator!, original = source.window!
            var checks = [String: Bool]()
            defer {
                if let path = ProcessInfo.processInfo.environment["OSHELL_FULLSCREEN_TAB_DETACH_OUTPUT"] {
                    let result: [String: Any] = ["passed": checks.values.allSatisfy { $0 }, "checks": checks]
                    try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                        .write(to: URL(fileURLWithPath: path))
                }
                windows.workspaces.forEach { $0.shutdown() }
                NSApp.terminate(nil)
            }
            source.configuration.preferences.metal = false
            source.newLocal()
            let remaining = source.selectedTab!
            source.newLocal()
            let moved = source.selectedTab!, pid = moved.activePane.terminal.process.shellPid
            try? await Task.sleep(for: .milliseconds(500))
            original.toggleFullScreen(nil)
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                if original.styleMask.contains(.fullScreen) && !source.fullscreenTransitionInProgress { break }
            }
            checks["enteredFullscreen"] = original.styleMask.contains(.fullScreen) && original.isKeyWindow &&
                !source.fullscreenTransitionInProgress
            guard checks["enteredFullscreen"] == true else { return }
            try? await Task.sleep(for: .milliseconds(500))
            let menu = source.sessionTabContextMenu(moved.id)
            let index = menu.indexOfItem(withTarget: source, andAction: #selector(WorkspaceController.moveTabToNewWindow(_:)))
            checks["menuActionPresent"] = index >= 0
            guard index >= 0 else { return }
            let keyObserver = WindowSelectionObserver()
            NotificationCenter.default.addObserver(keyObserver, selector: #selector(WindowSelectionObserver.becameKey(_:)),
                                                   name: NSWindow.didBecomeKeyNotification, object: nil)
            menu.performActionForItem(at: index)
            defer { NotificationCenter.default.removeObserver(keyObserver) }
            guard let destination = windows.workspaces.first(where: { $0 !== source }), let detached = destination.window else {
                checks["createdWindow"] = false
                return
            }
            checks["separateSpaceAndFocus"] = await stableFocus(destination, awayFrom: original)
            checks["ownsTabBeforeFirstActivation"] = keyObserver.tabs.first == moved.id
            checks["sourceStillFullscreen"] = original.styleMask.contains(.fullScreen) && source.selectedTab === remaining
            checks["independentWindows"] = detached.parent == nil && original.parent == nil &&
                detached.tabbingMode == .disallowed && (detached.tabbedWindows?.count ?? 0) <= 1
            checks["movedLiveTab"] = destination.selectedTab === moved && pid > 0 &&
                moved.activePane.terminal.process.shellPid == pid && moved.activePane.terminal.process.running
            guard checks["separateSpaceAndFocus"] == true else { return }
            selectWindow(original)
            checks["switchBackToFullscreen"] = await stableFocus(source, awayFrom: detached)
            guard checks["switchBackToFullscreen"] == true else { return }
            selectWindow(detached)
            checks["switchBackToDetached"] = await stableFocus(destination, awayFrom: original)
            checks["noUnexpectedWindowSwitch"] = keyObserver.tabs == [moved.id, remaining.id, moved.id]
            guard checks["switchBackToDetached"] == true else { return }
            if detached.styleMask.contains(.fullScreen) {
                detached.toggleFullScreen(nil)
                checks["exitOnlyDetachedFullscreen"] = await stableFocus(destination, awayFrom: original) &&
                    original.styleMask.contains(.fullScreen) && !detached.styleMask.contains(.fullScreen)
                guard checks["exitOnlyDetachedFullscreen"] == true else { return }
            }
            func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(allViews) }
            // Place the Desktop-Space window across the fullscreen screen coordinates
            // so we also verify an off-Space window never blocks fullscreen drag tear-off.
            detached.setFrame(NSRect(x: original.frame.minX + 20, y: original.frame.minY + 20,
                                     width: min(1200, original.frame.width - 40),
                                     height: min(900, original.frame.height - 40)), display: false)
            selectWindow(original)
            guard await stableFocus(source, awayFrom: detached) else {
                checks["returnToFullscreenForDrag"] = false
                return
            }
            source.newLocal()
            let dragCenterTab = source.selectedTab!, centerPID = dragCenterTab.activePane.terminal.process.shellPid
            source.newLocal()
            let dragChromeTab = source.selectedTab!, chromePID = dragChromeTab.activePane.terminal.process.shellPid
            try? await Task.sleep(for: .milliseconds(300))
            original.contentView?.layoutSubtreeIfNeeded()
            source.terminalHost.layoutSubtreeIfNeeded()

            guard let activeStrip = allViews(original.contentView!).compactMap({ $0 as? TabStripView }).first(where: { !$0.isHidden }) else {
                checks["fullscreenStripVisible"] = false
                return
            }
            let stripScreen = original.convertToScreen(activeStrip.convert(activeStrip.bounds, to: nil))
            checks["fullscreenStripJitterDoesNotDetach"] = source.finishTabDrag(
                dragChromeTab.id, at: NSPoint(x: stripScreen.midX, y: stripScreen.minY - 6), operation: [], cancelled: false
            ) == nil && windows.workspaces.count == 2

            let hostBounds = source.terminalHost.bounds
            let centerLocal = NSPoint(x: hostBounds.midX, y: hostBounds.midY)
            checks["fullscreenCenterTargetIsNewWindow"] = source.tabDropTarget(source: dragCenterTab.id, point: centerLocal)?.position == .newWindow
            guard let centerItem = activeStrip.items.first(where: { $0.id == dragCenterTab.id }) else {
                checks["fullscreenCenterItemFound"] = false
                return
            }
            let dragInfo = TabDragInfoFixture()
            dragInfo.draggingSource = centerItem
            dragInfo.draggingDestinationWindow = original
            dragInfo.draggingLocation = source.terminalHost.convert(centerLocal, to: nil)
            dragInfo.draggingPasteboard.setString(dragCenterTab.id.uuidString, forType: TabDropHost.pasteboardType)
            let beforeSubviews = source.terminalHost.subviews.count
            let entered = source.terminalHost.draggingEntered(dragInfo)
            checks["fullscreenCenterPreviewShown"] = entered == .move && source.terminalHost.subviews.count == beforeSubviews + 1
            let knownBeforeCenterDrop = Set(windows.workspaces.map(ObjectIdentifier.init))
            let droppedCenter = source.terminalHost.performDragOperation(dragInfo)
            source.terminalHost.concludeDragOperation(dragInfo)
            let centerScreen = original.convertToScreen(NSRect(origin: dragInfo.draggingLocation, size: .zero)).origin
            centerItem.finishDragging(at: centerScreen, operation: .move, cancelled: false)
            guard droppedCenter,
                  let centerWorkspace = windows.workspaces.first(where: { !knownBeforeCenterDrop.contains(ObjectIdentifier($0)) }) else {
                checks["fullscreenCenterDropDetached"] = false
                return
            }
            let centerFocused = await stableFocus(centerWorkspace, awayFrom: original)
            checks["fullscreenCenterDropDetached"] = windows.workspaces.count == 3 &&
                centerWorkspace.selectedTab === dragCenterTab &&
                dragCenterTab.activePane.terminal.process.shellPid == centerPID &&
                centerFocused
            guard checks["fullscreenCenterDropDetached"] == true else { return }

            selectWindow(original)
            guard await stableFocus(source, awayFrom: centerWorkspace.window!) else {
                checks["returnToFullscreenForChromeDrag"] = false
                return
            }
            original.contentView?.layoutSubtreeIfNeeded()
            guard let chromeStrip = allViews(original.contentView!).compactMap({ $0 as? TabStripView }).first(where: { !$0.isHidden }),
                  let chromeItem = chromeStrip.items.first(where: { $0.id == dragChromeTab.id }) else {
                checks["fullscreenChromeItemFound"] = false
                return
            }
            let updatedStripScreen = original.convertToScreen(chromeStrip.convert(chromeStrip.bounds, to: nil))
            let releaseAboveStrip = updatedStripScreen.maxY + 24 < original.frame.maxY - 4
                ? NSPoint(x: updatedStripScreen.midX, y: updatedStripScreen.maxY + 24)
                : NSPoint(x: updatedStripScreen.midX, y: max(original.frame.minY + 12, updatedStripScreen.minY - 40))
            let knownBeforeChromeDrop = Set(windows.workspaces.map(ObjectIdentifier.init))
            let chromeDetachedFlag = chromeItem.finishDragging(at: releaseAboveStrip, operation: [], cancelled: false)
            guard chromeDetachedFlag,
                  let chromeWorkspace = windows.workspaces.first(where: { !knownBeforeChromeDrop.contains(ObjectIdentifier($0)) }) else {
                checks["fullscreenOutsideStripReleaseDetached"] = false
                return
            }
            let chromeFocused = await stableFocus(chromeWorkspace, awayFrom: original)
            checks["fullscreenOutsideStripReleaseDetached"] = windows.workspaces.count == 4 &&
                !detached.isOnActiveSpace &&
                chromeWorkspace.selectedTab === dragChromeTab &&
                dragChromeTab.activePane.terminal.process.shellPid == chromePID &&
                chromeFocused &&
                original.styleMask.contains(.fullScreen) && source.selectedTab === remaining
        }
    }

    @MainActor private static func selectWindow(_ window: NSWindow) {
        if let menu = NSApp.windowsMenu, let index = menu.items.firstIndex(where: { $0.target === window }) {
            menu.performActionForItem(at: index)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @MainActor private final class WindowSelectionObserver: NSObject {
        private(set) var tabs = [UUID?]()
        @objc func becameKey(_ note: Notification) {
            guard let window = note.object as? WorkspaceWindow else { return }
            let tab = (window.windowController as? WorkspaceController)?.selectedTab
            if tabs.isEmpty || tabs.last != tab?.id { tabs.append(tab?.id) }
        }
    }

    static func run(_ workspace: WorkspaceController) {
        let timer = Timer(timeInterval: 0.3, repeats: false) { _ in exercise(workspace) }
        RunLoop.main.add(timer, forMode: .common)
    }
    private static func exercise(_ source: WorkspaceController) {
        let windows = source.windowCoordinator!, window = source.window!
        var checks = [String: Bool]()
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        func outside(_ window: NSWindow) -> NSPoint? {
            for screen in NSScreen.screens {
                let r = screen.visibleFrame.insetBy(dx: 8, dy: 8)
                for point in [NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.maxY), NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.maxX, y: r.minY)] where !window.frame.insetBy(dx: -12, dy: -12).contains(point) { return point }
            }
            return nil
        }
        var prefs = source.configuration; prefs.preferences.metal = false; _ = source.saveConfiguration(prefs)
        let screen = window.screen ?? NSScreen.main!
        if NSScreen.screens.count > 1, let otherScreen = NSScreen.screens.first(where: { $0 !== screen }) {
            let seamX = abs(otherScreen.frame.maxX - screen.frame.minX) < 4 ? screen.frame.minX : screen.frame.maxX
            let sharedMinY = max(screen.visibleFrame.minY, otherScreen.visibleFrame.minY)
            let sharedMaxY = min(screen.visibleFrame.maxY, otherScreen.visibleFrame.maxY)
            if sharedMaxY - sharedMinY > 200 {
                let straddleW = round(max(screen.visibleFrame.width, otherScreen.visibleFrame.width) * 0.72)
                let straddleRect = NSRect(x: seamX - round(straddleW / 2), y: sharedMinY + 40, width: straddleW, height: 480)
                let constrained0 = window.constrainFrameRect(straddleRect, to: screen)
                let constrained1 = window.constrainFrameRect(straddleRect, to: otherScreen)
                checks["multiMonitorStraddlePreservesOriginAndSize"] =
                    constrained0 == straddleRect && constrained1 == straddleRect
                let aboveMenuRect = NSRect(x: otherScreen.visibleFrame.minX + 40, y: otherScreen.visibleFrame.maxY + 120, width: 900, height: 500)
                let capped = window.constrainFrameRect(aboveMenuRect, to: otherScreen)
                checks["multiMonitorMenuBarCeilingClamped"] = capped.maxY <= otherScreen.visibleFrame.maxY + 1

                let selStart = NSSelectorFromString("_startWindowMoveWithEvent:")
                let selCgs = NSSelectorFromString("_cgsMoveWindow:moveGroup:")
                let selAfter = NSSelectorFromString("_setFrameAfterMove:")
                let selEnd = NSSelectorFromString("_endWindowMoveWithEvent:")
                if let mStart = class_getInstanceMethod(NSWindow.self, selStart),
                   let mCgs = class_getInstanceMethod(NSWindow.self, selCgs),
                   let mAfter = class_getInstanceMethod(NSWindow.self, selAfter),
                   let mEnd = class_getInstanceMethod(NSWindow.self, selEnd) {
                    let fnStart = unsafeBitCast(method_getImplementation(mStart), to: (@convention(c) (AnyObject, Selector, NSEvent) -> Void).self)
                    let fnCgs = unsafeBitCast(method_getImplementation(mCgs), to: (@convention(c) (AnyObject, Selector, NSRect, Bool) -> Void).self)
                    let fnAfter = unsafeBitCast(method_getImplementation(mAfter), to: (@convention(c) (AnyObject, Selector, NSRect) -> Void).self)
                    let fnEnd = unsafeBitCast(method_getImplementation(mEnd), to: (@convention(c) (AnyObject, Selector, NSEvent?) -> Void).self)
                    let probe = WorkspaceWindow(
                        contentRect: NSRect(x: screen.visibleFrame.minX + 80, y: sharedMinY + 60, width: straddleW, height: 760),
                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                        backing: .buffered,
                        defer: false
                    )
                    probe.alphaValue = 0
                    probe.orderFront(nil)
                    let startOrigin = NSPoint(x: screen.visibleFrame.minX + 80, y: sharedMinY + 60)
                    let endOrigin = NSPoint(x: otherScreen.visibleFrame.minX + 60, y: otherScreen.visibleFrame.minY + 80)
                    probe.setFrame(NSRect(origin: startOrigin, size: NSSize(width: straddleW, height: 760)), display: false)
                    if let down = NSEvent.mouseEvent(
                        with: .leftMouseDown,
                        location: NSPoint(x: 320, y: 740),
                        modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: probe.windowNumber,
                        context: nil,
                        eventNumber: 1,
                        clickCount: 1,
                        pressure: 1
                    ) {
                        fnStart(probe, selStart, down)
                        var maxJump: CGFloat = 0
                        let steps = 16
                        for idx in 0...(steps * 2) {
                            let t: CGFloat = idx <= steps
                                ? CGFloat(idx) / CGFloat(steps)
                                : CGFloat(steps * 2 - idx) / CGFloat(steps)
                            let targetOrigin = NSPoint(
                                x: round(startOrigin.x + (endOrigin.x - startOrigin.x) * t),
                                y: round(startOrigin.y + (endOrigin.y - startOrigin.y) * t)
                            )
                            let rect = NSRect(origin: targetOrigin, size: NSSize(width: straddleW, height: 760))
                            fnCgs(probe, selCgs, rect, false)
                            fnAfter(probe, selAfter, rect)
                            maxJump = max(
                                maxJump,
                                abs(probe.frame.origin.x - targetOrigin.x),
                                abs(probe.frame.origin.y - targetOrigin.y),
                                abs(probe.frame.width - straddleW),
                                abs(probe.frame.height - 760)
                            )
                        }
                        fnEnd(probe, selEnd, nil)
                        checks["multiMonitorLiveCrossScreenMoveZeroJump"] =
                            maxJump <= 0.5 && !UserDefaults.standard.bool(forKey: "NSScreenLayoutAdjustOnWindowMove")
                    }
                    probe.orderOut(nil)
                }
            }
        }
        window.setFrame(NSRect(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40, width: 820, height: 500), display: true)
        source.newLocal(); let tab = source.selectedTab!
        source.splitVertical()
        let panes = tab.layout.panes, pids = panes.map { $0.terminal.process.shellPid }
        panes.enumerated().forEach { i, pane in pane.receive(Data("\r\nDETACHED-HISTORY-\(i)\r\n".utf8)) }
        source.newLocal(); let other = source.selectedTab!
        let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
        if let point = outside(window) {
            checks["internalRejectedDropDoesNotDetach"] = source.finishTabDrag(tab.id, at: center, operation: [], cancelled: false) == nil
            checks["cancelledOutsideDropDoesNotDetach"] = source.finishTabDrag(tab.id, at: point, operation: [], cancelled: true) == nil
            checks["acceptedDropDoesNotCreateAnotherWindow"] = source.finishTabDrag(tab.id, at: point, operation: .move, cancelled: false) == nil
            checks["smallBoundaryJitterDoesNotDetach"] = source.finishTabDrag(tab.id, at: NSPoint(x: window.frame.maxX + 6, y: window.frame.midY), operation: [], cancelled: false) == nil
            checks["unknownTabDoesNotCreateWindow"] = source.finishTabDrag(UUID(), at: point, operation: [], cancelled: false) == nil
            let modal = PopupAlert(); modal.messageText = "隔离拖动取消测试"; modal.addButton(withTitle: "关闭")
            let dismiss = Timer(timeInterval: 0.1, repeats: false) { _ in
                checks["modalPreventsDetaching"] = source.finishTabDrag(tab.id, at: point, operation: [], cancelled: false) == nil
                _ = PopupKeyboard.dismiss(window: modal.window)
            }
            RunLoop.main.add(dismiss, forMode: .common); RunLoop.main.add(dismiss, forMode: .modalPanel); _ = modal.runModal()
            checks["noUnintendedWindowCreated"] = windows.workspaces.count == 1
            _ = source.moveTab(tab.id, beside: other.id, position: .right)
            source.window?.contentView?.layoutSubtreeIfNeeded()
            let item = views(window.contentView!).compactMap { $0 as? TabStripView.Item }.first { $0.id == tab.id }!
            source.syncTargets = Set(panes.map(\.id)); source.composerTargets = source.syncTargets; source.quickSendSelected = source.syncTargets
            source.rebuildWorkspace() // Old strip disappears; completion must still reach the owning workspace.
            item.finishDragging(at: point, operation: [], cancelled: false)
            if let destination = windows.workspaces.first(where: { $0 !== source }) {
                checks["outsideReleaseCreatesExactlyOneWindow"] = windows.workspaces.count == 2
                checks["sameTabAndSplitPanesMoved"] = destination.tabs.first === tab && tab.layout.panes.elementsEqual(panes, by: { $0 === $1 }) && panes.count == 2
                checks["ptyProcessesRemainAlive"] = pids.allSatisfy { $0 > 0 } && panes.map { $0.terminal.process.shellPid } == pids && panes.allSatisfy { !$0.isShutdown }
                checks["terminalHistoryPreserved"] = panes.enumerated().allSatisfy { i, pane in String(decoding: pane.terminal.getTerminal().getBufferAsData(), as: UTF8.self).contains("DETACHED-HISTORY-\(i)") }
                checks["movedViewsBelongToNewWindow"] = panes.allSatisfy { $0.view.window === destination.window }
                checks["sourceKeepsOtherTab"] = source.tabs.count == 1 && source.tabs[0] === other
                checks["sourceBroadcastTargetsRemoved"] = source.syncTargets.isEmpty && source.composerTargets.isEmpty && source.quickSendSelected.isEmpty
                panes[0].onFocus?(panes[0]); checks["focusCallbackRebound"] = destination.selectedTab === tab && tab.activePane === panes[0]
                checks["newWindowIsOnDropScreen"] = NSScreen.screens.contains { $0.frame.contains(point) && $0.visibleFrame.insetBy(dx: -2, dy: -2).contains(destination.window!.frame) }
                item.finishDragging(at: point, operation: [], cancelled: false)
                checks["duplicateCompletionDoesNotDuplicateTab"] = windows.workspaces.count == 2 && destination.tabs.count == 1
                source.shutdown(); source.window?.close()
                checks["closingOriginalDoesNotStopMovedSessions"] = panes.allSatisfy { !$0.isShutdown && $0.terminal.process.shellPid > 0 }
                if let lastPoint = outside(destination.window!), let final = destination.finishTabDrag(tab.id, at: lastPoint, operation: [], cancelled: false) {
                    checks["lastTabCanDetach"] = destination.tabs.isEmpty && final.tabs.first === tab
                    checks["emptySourceClosesAfterLastTabDetaches"] = destination.window?.isVisible == false && !windows.workspaces.contains { $0 === destination }
                    checks["lastTabStillUsesOriginalPTYs"] = panes.map { $0.terminal.process.shellPid } == pids
                    if NSScreen.screens.count > 1,
                       let srcScreen = final.window?.screen ?? NSScreen.main,
                       let secondScreen = NSScreen.screens.first(where: { $0 !== srcScreen }) {
                        final.newLocal()
                        let crossTab = final.selectedTab!
                        let dropPt = NSPoint(x: secondScreen.visibleFrame.midX, y: secondScreen.visibleFrame.midY)
                        let buried = windows.newWindow()
                        buried.newLocal()
                        buried.window?.setFrame(NSRect(x: dropPt.x - 300, y: dropPt.y - 200, width: 600, height: 400), display: true)
                        let foreignCover = NSWindow(contentRect: NSRect(x: dropPt.x - 320, y: dropPt.y - 220, width: 640, height: 440),
                                                    styleMask: [.titled], backing: .buffered, defer: false)
                        foreignCover.isReleasedWhenClosed = false
                        foreignCover.orderFrontRegardless()
                        let crossDetached = final.finishTabDrag(crossTab.id, at: dropPt, operation: [], cancelled: false)
                        checks["occludedWindowOnSecondScreenDoesNotBlockDetach"] =
                            crossDetached != nil && crossDetached !== buried &&
                            crossDetached?.window?.screen === secondScreen &&
                            crossDetached?.selectedTab === crossTab
                        foreignCover.close()
                    }
                } else { checks["lastTabCanDetach"] = false }
            } else { checks["outsideReleaseCreatesExactlyOneWindow"] = false }
        } else { checks["screenHasDropSpace"] = false }
        if let output = ProcessInfo.processInfo.environment["OSHELL_TAB_DETACH_OUTPUT"] { try? JSONSerialization.data(withJSONObject: ["passed": checks.values.allSatisfy { $0 }, "checks": checks], options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: output)) }
        print("Tab detach checks:", checks.count, "failures:", checks.filter { !$0.value }.keys.sorted())
        windows.workspaces.forEach { $0.shutdown() }; NSApp.terminate(nil)
    }
}
