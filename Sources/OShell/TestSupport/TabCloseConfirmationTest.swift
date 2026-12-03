// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import OShellCore

enum TabCloseConfirmationTest {
    static func run(_ workspace: WorkspaceController) {
        RunLoop.main.add(Timer(timeInterval: 0.1, repeats: false) { _ in exercise(workspace) }, forMode: .common)
    }
    private static func exercise(_ workspace: WorkspaceController) {
        var checks = [String: Bool]()
        func views(_ view: NSView) -> [NSView] { [view] + ((view as? NSTabView)?.tabViewItems.compactMap(\.view) ?? view.subviews).flatMap(views) }
        func checkbox(_ view: NSView) -> NSButton? { views(view).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "tabs.confirmClose" } }
        if AppTestHarness.background {
            AppTestHarness.presentAlert = { _ in checks["noUnexpectedAlert"] = false; return .abort }
        }
        defer { AppTestHarness.presentAlert = nil; AppTestHarness.presentSettings = nil }
        func prompt(_ action: () -> Void, answer: String = "取消", suppress: Bool = false, beforeResponse: (() -> Void)? = nil) -> Bool {
            var appeared = false
            if AppTestHarness.background {
                let previous = AppTestHarness.presentAlert
                AppTestHarness.presentAlert = { alert in
                    appeared = true
                    checks["suppressionAvailable"] = alert.showsSuppressionButton && alert.suppressionButton?.title == "以后关闭标签和分屏不再提示"
                    checks["suppressionInitiallyUnchecked"] = alert.suppressionButton?.state == .off
                    checks["settingsLocationExplained"] = alert.informativeText.contains("设置 → 标签 → 关闭标签前确认")
                    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                        alert.window.appearance = NSAppearance(named: appearance)
                        alert.layout()
                        if let toggle = alert.suppressionButton, let parent = toggle.superview, let content = alert.window.contentView {
                            checks["suppressionFits." + appearance.rawValue] = !toggle.isHiddenOrHasHiddenAncestor && content.bounds.contains(parent.convert(toggle.frame, to: content))
                        } else { checks["suppressionFits." + appearance.rawValue] = false }
                    }
                    alert.suppressionButton?.state = suppress ? .on : .off
                    beforeResponse?()
                    return answer == "关闭" ? .alertFirstButtonReturn : .alertSecondButtonReturn
                }
                defer { AppTestHarness.presentAlert = previous }
                action(); return appeared
            }
            let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
                guard let root = NSApp.modalWindow?.contentView else { return }
                appeared = true
                let suppression = views(root).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "tabs.suppressCloseConfirmation" }
                checks["suppressionAvailable"] = suppression != nil
                suppression?.state = suppress ? .on : .off
                beforeResponse?()
                views(root).compactMap { $0 as? NSButton }.first { $0.title == answer }?.performClick(nil)
            }
            RunLoop.main.add(timer, forMode: .common); RunLoop.main.add(timer, forMode: .modalPanel)
            action(); timer.invalidate(); return appeared
        }
        func setEnabled(_ enabled: Bool) throws {
            let view = SessionTitleSettingsView()
            guard let toggle = checkbox(view) else { throw ModelError.invalid("Missing confirmation option") }
            toggle.state = enabled ? .on : .off
            try view.apply(profiles: workspace.configuration.profiles)
        }
        do {
            let legacy = Data(#"{"version":1,"defaultMode":"sessionName","overrides":{}}"#.utf8)
            checks["legacyDefaultsToConfirmation"] = try JSONDecoder().decode(SessionTitleSettings.self, from: legacy).confirmTabClose
            checks["defaultEnabled"] = SessionTitleSettings.shouldConfirmTabClose
            let draft = SessionTitleSettingsView(); checkbox(draft)?.state = .off
            checks["unappliedDraftHasNoEffect"] = SessionTitleSettings.shouldConfirmTabClose
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            let before = try encoder.encode(workspace.configuration)
            workspace.newLocal()
            guard let first = workspace.selectedTab else { throw ModelError.invalid("Missing local tab") }
            checks["activeFixture"] = first.activePane.hasActiveProcess
            checks["shortcutPathPrompts"] = prompt { workspace.closeTab() }
            checks["cancelPreservesTab"] = workspace.tabs.contains { $0 === first } && !first.activePane.isShutdown
            checks["cancelWithSuppressionPrompts"] = prompt({ workspace.closeTab() }, suppress: true)
            checks["cancelDoesNotSaveSuppression"] = SessionTitleSettings.shouldConfirmTabClose && workspace.tabs.contains { $0 === first }
            workspace.newLocal()
            checks["confirmWithoutSuppressionPrompts"] = prompt({ workspace.closeTab() }, answer: "关闭")
            checks["ordinaryConfirmationKeepsEnabled"] = SessionTitleSettings.shouldConfirmTabClose && workspace.tabs.count == 1
            guard let root = workspace.window?.contentView, let strip = views(root).compactMap({ $0 as? TabStripView }).first else { throw ModelError.invalid("Missing tab strip") }
            let concurrentID = UUID()
            checks["closeButtonCanSuppress"] = prompt({ strip.onClose?(first.id) }, answer: "关闭", suppress: true, beforeResponse: {
                do { try SessionTitleSettings.set(.passive, for: concurrentID) }
                catch { checks["concurrentWrite"] = false }
            })
            checks["savedDisabled"] = try !SessionTitleSettings.load().confirmTabClose
            checks["otherLocalSettingsPreserved"] = try SessionTitleSettings.load().overrides[concurrentID.uuidString.lowercased()] == .passive
            checks["reopenedSettingsShowsDisabled"] = checkbox(SessionTitleSettingsView())?.state == .off
            checks["closeButtonEndsTab"] = !workspace.tabs.contains { $0 === first } && first.activePane.isShutdown
            workspace.newLocal()
            guard let another = workspace.selectedTab else { throw ModelError.invalid("Missing second local tab") }
            checks["closeButtonSkipsPrompt"] = !prompt { strip.onClose?(another.id) } && workspace.tabs.isEmpty
            workspace.newLocal(); let menu = NSMenuItem(); menu.representedObject = workspace.selectedTab?.id
            checks["menuSkipsPrompt"] = !prompt { workspace.closeTabFromMenu(menu) } && workspace.tabs.isEmpty
            workspace.newLocal()
            checks["shortcutSkipsPrompt"] = !prompt { workspace.closeTab() } && workspace.tabs.isEmpty
            workspace.newLocal(); workspace.splitVertical()
            guard let split = workspace.selectedTab, split.layout.panes.count == 2 else { throw ModelError.invalid("Missing split fixture") }
            let closing = split.activePane
            checks["splitSkipsPrompt"] = !prompt { workspace.closeSessionPane(closing) }
            checks["splitKeepsOtherPane"] = closing.isShutdown && split.layout.panes.count == 1 && !split.activePane.isShutdown
            let other = workspace.windowCoordinator?.newWindow(); other?.newLocal()
            checks["otherWindowUsesGlobalOption"] = !prompt { other?.closeTab() } && other?.tabs.isEmpty == true
            try setEnabled(true)
            checks["reenabledPrompts"] = prompt({ workspace.closeTab() }, answer: "关闭")
            checks["confirmClosesTab"] = workspace.tabs.isEmpty
            workspace.newLocal(); workspace.splitVertical()
            guard let splitAgain = workspace.selectedTab else { throw ModelError.invalid("Missing split tab") }
            checks["splitCanSuppress"] = prompt({ workspace.closeSessionPane(splitAgain.activePane) }, answer: "关闭", suppress: true)
            checks["splitSuppressionPersists"] = !SessionTitleSettings.shouldConfirmTabClose && splitAgain.layout.panes.count == 1
            checks["splitSuppressionAppliesToTabs"] = !prompt { workspace.closeTab() } && workspace.tabs.isEmpty
            try setEnabled(true)
            if AppTestHarness.background, let window = other?.window {
                other?.newLocal()
                var windowPrompt = false
                let previous = AppTestHarness.presentAlert
                AppTestHarness.presentAlert = { alert in
                    windowPrompt = alert.messageText == "关闭此窗口？" && !alert.showsSuppressionButton
                    return .alertSecondButtonReturn
                }
                // Window confirmation is independent of the tab preference.
                try setEnabled(false)
                checks["windowConfirmationUnaffected"] = other?.windowShouldClose(window) == false && windowPrompt
                AppTestHarness.presentAlert = previous
                other?.shutdown()
                try setEnabled(true)
            }
            workspace.newBlankTab()
            checks["blankNeedsNoConfirmation"] = !prompt { workspace.closeTab() } && workspace.tabs.isEmpty
            checks["sharedConfigurationUnchanged"] = try encoder.encode(workspace.configuration) == before
            func inspectSettings(_ window: NSWindow, tabs: NSTabView) {
                guard let root = window.contentView else { checks["settingsOptionVisible"] = false; return }
                tabs.selectTabViewItem(withIdentifier: "titles"); root.layoutSubtreeIfNeeded()
                if let toggle = checkbox(root), let parent = toggle.superview {
                    checks["settingsOptionVisible"] = !toggle.isHiddenOrHasHiddenAncestor && root.bounds.contains(parent.convert(toggle.frame, to: root))
                    checks["reopenedSettingsShowsEnabled"] = toggle.state == .on
                } else { checks["settingsOptionVisible"] = false }
            }
            if AppTestHarness.background {
                AppTestHarness.presentSettings = { window, tabs in inspectSettings(window, tabs: tabs); return .cancel }
                workspace.showPreferences()
                // A future/corrupt local settings file must not be replaced by suppression.
                let saved = try Data(contentsOf: SessionTitleSettings.url)
                defer { try? saved.write(to: SessionTitleSettings.url) }
                let future = Data(#"{"version":99,"defaultMode":"sessionName","overrides":{}}"#.utf8)
                try future.write(to: SessionTitleSettings.url)
                var reported = false
                AppTestHarness.presentAlert = { alert in
                    if alert.showsSuppressionButton { alert.suppressionButton?.state = .on }
                    else { reported = alert.informativeText.contains("未能保存“不再提示”设置") }
                    return .alertFirstButtonReturn
                }
                checks["saveFailureStillConfirmsCurrentClose"] = Dialogs.confirmTabClose("关闭此标签？", text: "Synthetic local settings failure")
                checks["saveFailureExplained"] = reported
                checks["futureSettingsNotOverwritten"] = try Data(contentsOf: SessionTitleSettings.url) == future
                checks["saveFailureKeepsConfirmation"] = SessionTitleSettings.shouldConfirmTabClose
            } else {
                let close = Timer(timeInterval: 0.15, repeats: false) { _ in
                    guard let window = NSApp.modalWindow, let root = window.contentView,
                          let tabs = views(root).compactMap({ $0 as? NSTabView }).first else { checks["settingsOptionVisible"] = false; NSApp.abortModal(); return }
                    inspectSettings(window, tabs: tabs)
                    _ = PopupKeyboard.dismiss(window: window)
                }
                RunLoop.main.add(close, forMode: .common); RunLoop.main.add(close, forMode: .modalPanel)
                workspace.showPreferences()
            }
        } catch { checks["unexpectedError"] = false; print("Tab close fixture:", error.localizedDescription) }
        if let path = ProcessInfo.processInfo.environment["OSHELL_TAB_CLOSE_CONFIRMATION_OUTPUT"] { try? JSONSerialization.data(withJSONObject: ["passed": checks.values.allSatisfy { $0 }, "checks": checks], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path)) }
        workspace.windowCoordinator?.workspaces.forEach { $0.shutdown() }; NSApp.terminate(nil)
    }
}
