// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

enum UpdateFeatureTest {
    static func run(_ workspace: WorkspaceController) {
        var checks = [String: Bool]()
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func menuItems(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { [$0] + ($0.submenu.map(menuItems) ?? []) } }
        do {
            let master = "startup-update-fixture"
            var protected = Configuration()
            protected.masterPasswordVerifier = try MasterPasswordProtection.createVerifier(master)
            protected.preferences.updateRepository = ""
            let protectedStore = ConfigurationStore(directory: workspace.store.url.deletingLastPathComponent().appendingPathComponent("protected-update"))
            let locked = WorkspaceController(store: protectedStore, configuration: protected)
            checks["protectedStartupInitiallyDisablesUpdate"] = !locked.isSecurityUnlocked && !locked.updateButton.isEnabled && locked.tabs.isEmpty
            var callbackReady = false
            locked.whenStartupUnlocked { allowed in callbackReady = allowed && locked.updateButton.isEnabled }
            let unlockTimer = Timer(timeInterval: 0.05, repeats: true) { _ in
                guard let root = NSApp.modalWindow?.contentView,
                      let field = views(root).compactMap({ $0 as? NSSecureTextField }).first else { return }
                field.stringValue = master
                views(root).compactMap { $0 as? NSButton }.first { $0.title == "解锁" }?.performClick(nil)
            }
            RunLoop.main.add(unlockTimer, forMode: .common); RunLoop.main.add(unlockTimer, forMode: .modalPanel)
            checks["protectedStartupUnlockSucceeds"] = locked.unlockAtStartup(); unlockTimer.invalidate()
            checks["unlockEnablesUpdateWithoutSession"] = locked.updateButton.isEnabled && locked.tabs.isEmpty && !locked.appUpdater.started
            checks["unlockRefreshesBeforeCallbacks"] = callbackReady
            checks["unlockKeepsSessionActionsDisabled"] = !locked.sessionPropertiesControl.isEnabled(forSegment: 0) && !locked.splitButton.isEnabled && locked.sessionPropertiesControl.isEnabled(forSegment: 1)
            var openedUpdateSettings = false
            let settingsTimer = Timer(timeInterval: 0.05, repeats: true) { _ in
                guard let window = NSApp.modalWindow, let root = window.contentView else { return }
                let tabs = views(root).compactMap { $0 as? NSTabView }.first
                openedUpdateSettings = tabs?.selectedTabViewItem?.identifier as? String == "updates"
                _ = PopupKeyboard.dismiss(window: window)
            }
            RunLoop.main.add(settingsTimer, forMode: .common); RunLoop.main.add(settingsTimer, forMode: .modalPanel)
            locked.updateButton.performClick(nil); settingsTimer.invalidate()
            checks["freshUnlockedToolbarClickWorks"] = openedUpdateSettings && locked.tabs.isEmpty
            locked.shutdown(); locked.window?.close()
            let denied = WorkspaceController(store: protectedStore, configuration: protected)
            denied.completeStartupUnlock(false)
            checks["cancelledUnlockDoesNotEnableUpdate"] = !denied.updateButton.isEnabled && !denied.isSecurityUnlocked
            denied.completeStartupUnlock(true)
            checks["startupDecisionRemainsFinal"] = !denied.updateButton.isEnabled && !denied.isSecurityUnlocked
            denied.shutdown(); denied.window?.close()
            PasswordVault.shared.configureLocalStorage(directory: workspace.store.url.deletingLastPathComponent())
            PasswordVault.shared.configureProtection(workspace.configuration, reconcileBiometrics: false)
            try workspace.appUpdater.configure()
            checks["emptyRepositoryDoesNotStartUpdater"] = !workspace.appUpdater.started
            let items = NSApp.mainMenu.map(menuItems) ?? []
            checks["checkMenuExists"] = items.contains { $0.action == #selector(WorkspaceController.checkForUpdates) }
            checks["settingsMenuExists"] = items.contains { $0.action == #selector(WorkspaceController.showUpdatePreferences) }
            let view = UpdateSettingsView(preferences: workspace.configuration.preferences)
            checks["optionalTerminalDefaultOff"] = view.installTerminal.state == .off && !LocalTerminalUpdate.enabled
            checks["manageTerminalButtonPresent"] = view.manageTerminalButton.identifier?.rawValue == "updates.manageLocalTerminal" && view.manageTerminalButton.isEnabled
            checks["automaticChecksDefaultOff"] = view.automatic.state == .off
            view.repository.stringValue = "http://github.com/example/project"
            checks["invalidSourceRejected"] = (try? view.values(updating: workspace.configuration.preferences)) == nil
            view.repository.stringValue = "https://github.com/example/project.git"
            let parsed = try view.values(updating: workspace.configuration.preferences)
            checks["repositoryURLNormalized"] = parsed.updateRepository == "example/project"
            view.repository.stringValue = ""; view.automatic.state = .on
            checks["automaticChecksRequireRepository"] = (try? view.values(updating: workspace.configuration.preferences)) == nil
            var timer = Timer(timeInterval: 0.03, repeats: true) { _ in
                if let window = NSApp.modalWindow { _ = PopupKeyboard.dismiss(window: window) }
            }
            RunLoop.main.add(timer, forMode: .modalPanel); let before = workspace.configurationRevision
            workspace.updateButton.performClick(nil); timer.invalidate()
            checks["toolbarCheckAvailable"] = workspace.updateButton.isEnabled && workspace.updateButton.toolTip?.contains("升级确认") == true
            checks["unconfiguredCheckOpensCancellableSettings"] = workspace.configurationRevision == before && !workspace.appUpdater.started
            let defaultsDomain = (Bundle.main.object(forInfoDictionaryKey: "SUDefaultsDomain") as? String ?? Bundle.main.bundleIdentifier!) as CFString
            CFPreferencesSetAppValue("SUFeedURL" as CFString, "https://example.invalid/old-appcast.xml" as CFString, defaultsDomain)
            CFPreferencesAppSynchronize(defaultsDomain)
            var edited = false
            timer = Timer(timeInterval: 0.03, repeats: true) { _ in
                guard !edited, let root = NSApp.modalWindow?.contentView else { return }
                guard let field = views(root).first(where: { $0.identifier?.rawValue == "updates.repository" }) as? NSTextField else { return }
                guard let choice = views(root).first(where: { $0.identifier?.rawValue == "updates.installLocalTerminal" }) as? NSButton else { return }
                choice.state = .on
                field.stringValue = "example/project"; edited = true
                views(root).compactMap { $0 as? NSButton }.first { $0.title == "应用" }?.performClick(nil)
            }
            RunLoop.main.add(timer, forMode: .modalPanel); workspace.showUpdatePreferences(); timer.invalidate()
            checks["optionalTerminalChoicePersisted"] = LocalTerminalUpdate.enabled && UpdateSettingsView(preferences: workspace.configuration.preferences).installTerminal.state == .on
            LocalTerminalUpdate.setEnabled(false)
            checks["disablingAutoUpdateStaysDisabled"] = !LocalTerminalUpdate.enabled
            LocalTerminalUpdate.setEnabled(true)
            checks["reenablingAutoUpdateWorks"] = LocalTerminalUpdate.enabled
            // 验证 oTerm 自动/手动版本配对决策矩阵
            checks["decideAutoExactMatchInstalls"] = LocalTerminalUpdate.decideSync(
                installedBuild: nil, installedIsLegacyName: false, hostBuild: 125, remoteVersion: "0.7.1", remoteBuild: 125, isAutomatic: true
            ) == .install
            checks["decideAutoAheadRemoteSkipped"] = LocalTerminalUpdate.decideSync(
                installedBuild: nil, installedIsLegacyName: false, hostBuild: 125, remoteVersion: "0.7.2", remoteBuild: 126, isAutomatic: true
            ) == .aheadRemoteSkipped(hostBuild: 125, remoteVersion: "0.7.2", remoteBuild: 126)
            checks["decideStaleRemoteNotFalseUpToDate"] = LocalTerminalUpdate.decideSync(
                installedBuild: 124, installedIsLegacyName: false, hostBuild: 125, remoteVersion: "0.7.0", remoteBuild: 124, isAutomatic: false
            ) == .staleRemote(requiredBuild: 125, remoteBuild: 124)
            checks["decideAutoStaleRemoteReportsStale"] = LocalTerminalUpdate.decideSync(
                installedBuild: 124, installedIsLegacyName: false, hostBuild: 125, remoteVersion: "0.7.0", remoteBuild: 124, isAutomatic: true
            ) == .staleRemote(requiredBuild: 125, remoteBuild: 124)
            checks["decideManualAheadAsksConfirm"] = LocalTerminalUpdate.decideSync(
                installedBuild: 125, installedIsLegacyName: false, hostBuild: 125, remoteVersion: "0.7.2", remoteBuild: 126, isAutomatic: false
            ) == .confirmAhead
            checks["decideInstalledExactMatchUpToDate"] = LocalTerminalUpdate.decideSync(
                installedBuild: 125, installedIsLegacyName: false, hostBuild: 125, remoteVersion: "0.7.1", remoteBuild: 125, isAutomatic: true
            ) == .upToDate
            // 验证 oTerm 应用发现一致性、可执行文件校验及偏好能力探测
            let probeRoot = workspace.store.url.deletingLastPathComponent().appendingPathComponent("oterm-discovery-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: probeRoot, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: probeRoot) }
            let siblingDir = probeRoot.appendingPathComponent("Sibling", isDirectory: true)
            let sysApps = probeRoot.appendingPathComponent("SystemApps", isDirectory: true)
            let userApps = probeRoot.appendingPathComponent("UserApps", isDirectory: true)
            for dir in [siblingDir, sysApps, userApps] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let brokenBundle = siblingDir.appendingPathComponent("oTerm.app", isDirectory: true)
            try FileManager.default.createDirectory(at: brokenBundle.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)
            let termMeta: [String: Any] = [
                "CFBundleIdentifier": "app.oshell.test-terminal",
                "OShellHostBundleIdentifier": "app.oshell.test-host",
                "OShellOwnsLocalWindows": true,
                "CFBundleExecutable": "oTerm",
                "CFBundleShortVersionString": "0.7.1",
                "CFBundleVersion": "125",
            ]
            try PropertyListSerialization.data(fromPropertyList: termMeta, format: .xml, options: 0)
                .write(to: brokenBundle.appendingPathComponent("Contents/Info.plist"))
            checks["brokenBundleWithoutExecutableRejected"] = OShellAppPair.validateTerminalBundle(
                brokenBundle, identifier: "app.oshell.test-terminal", hostIdentifier: "app.oshell.test-host"
            ) == nil
            let validBundle = sysApps.appendingPathComponent("oTerm.app", isDirectory: true)
            try FileManager.default.createDirectory(at: validBundle.appendingPathComponent("Contents/MacOS", isDirectory: true), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: termMeta, format: .xml, options: 0)
                .write(to: validBundle.appendingPathComponent("Contents/Info.plist"))
            let fakeExec = validBundle.appendingPathComponent("Contents/MacOS/oTerm")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeExec)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeExec.path)
            let discovered = OShellAppPair.discoverTerminalBundles(
                siblingOf: siblingDir.appendingPathComponent("OShell.app"),
                identifier: "app.oshell.test-terminal",
                hostIdentifier: "app.oshell.test-host",
                systemApplications: sysApps,
                userApplications: userApps
            )
            checks["discoverSkipsBrokenAndFindsValidInSystemApps"] = discovered.count == 1
                && discovered[0].url.standardizedFileURL == validBundle.standardizedFileURL
            if let found = discovered.first {
                let existingInfo = LocalTerminalUpdate.InstalledInfo(
                    url: found.url, version: found.version, build: found.build, isLegacyName: found.isLegacyName, isRunning: false
                )
                let resolvedDest = try LocalTerminalUpdate.resolveDestination(
                    existing: existingInfo,
                    siblingOf: siblingDir.appendingPathComponent("OShell.app"),
                    userApplications: userApps
                )
                checks["resolveDestinationUpdatesExistingLocationInPlace"] = resolvedDest.standardizedFileURL == validBundle.standardizedFileURL
            } else {
                checks["resolveDestinationUpdatesExistingLocationInPlace"] = false
            }
            let legacyHost = probeRoot.appendingPathComponent("LegacyOShell.app", isDirectory: true)
            try FileManager.default.createDirectory(at: legacyHost.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "app.oshell.mac", "CFBundleVersion": "125"], format: .xml, options: 0)
                .write(to: legacyHost.appendingPathComponent("Contents/Info.plist"))
            let modernHost = probeRoot.appendingPathComponent("ModernOShell.app", isDirectory: true)
            try FileManager.default.createDirectory(at: modernHost.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "app.oshell.mac", "CFBundleVersion": "126", "OShellSupportsPreferencesLauncher": true], format: .xml, options: 0)
                .write(to: modernHost.appendingPathComponent("Contents/Info.plist"))
            checks["preferencesCapabilityDetectsLegacyAndModern"] = (Bundle(url: legacyHost).map { !OShellAppPair.supportsPreferencesLauncher($0) } == true)
                && (Bundle(url: modernHost).map { OShellAppPair.supportsPreferencesLauncher($0) } == true)
            checks["settingsPersisted"] = try workspace.store.load().preferences.updateRepository == "example/project"
            checks["oldFeedOverrideCleared"] = CFPreferencesCopyAppValue("SUFeedURL" as CFString, defaultsDomain) == nil
            checks["checksUseStaticPages"] = try UpdateSource("example/project").staticMetadataURL.absoluteString == "https://example.github.io/project/updates/macos15.json"
            checks["otermUsesStaticPages"] = try UpdateSource("example/project").staticOTermMetadataURL.absoluteString == "https://example.github.io/project/updates/oterm-macos15.json"
            checks["configuredButtonIsAvailable"] = workspace.updateButton.isEnabled
            checks["configuredManualUpdaterStarts"] = workspace.appUpdater.started && !workspace.appUpdater.isBusy
            workspace.newLocal(); let pane = workspace.selectedTab!.activePane, pid = pane.terminal.process.shellPid
            timer = Timer(timeInterval: 0.03, repeats: true) { _ in
                guard let root = NSApp.modalWindow?.contentView else { return }
                views(root).compactMap { $0 as? NSButton }.first { $0.title == "取消" }?.performClick(nil)
            }
            RunLoop.main.add(timer, forMode: .modalPanel); let quit = workspace.canQuit(forUpdate: true); timer.invalidate()
            checks["cancelUpdateQuitPreservesLiveSession"] = !quit && !pane.isShutdown && pane.terminal.process.shellPid == pid && pane.terminal.process.running
            checks["signedArchivesAndFeedsRequired"] = Bundle.main.object(forInfoDictionaryKey: "SURequireSignedFeed") as? Bool == true && Bundle.main.object(forInfoDictionaryKey: "SUVerifyUpdateBeforeExtraction") as? Bool == true
            checks["automaticInstallationDisabled"] = Bundle.main.object(forInfoDictionaryKey: "SUAllowsAutomaticUpdates") as? Bool == false
        } catch { checks["unexpectedError"] = false; print(error.localizedDescription) }
        let path = ProcessInfo.processInfo.environment["OSHELL_UPDATE_FEATURE_OUTPUT"] ?? "/tmp/oshell-update-feature.json"
        try? JSONSerialization.data(withJSONObject: ["passed": checks.values.allSatisfy { $0 }, "checks": checks], options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: path))
        workspace.shutdown(); NSApp.terminate(nil)
    }
}
