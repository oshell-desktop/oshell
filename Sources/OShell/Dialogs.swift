// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

enum Dialogs {
    static func session(_ existing: SessionProfile? = nil, profiles: [SessionProfile] = [], directories: [String] = [], initialDirectory: String = "服务器", kind: SessionKind = .ssh, defaults: SessionDefaults = SessionDefaults(), proxies: [ProxyProfile] = [], manageProxies: (() -> [ProxyProfile])? = nil, localMode: SSHSessionMode? = nil, localSelection: ((SSHSessionMode, TargetPasswordChange?) -> Void)? = nil, titleSelection: ((UUID, SessionTitleDisplayMode) -> Void)? = nil) -> SessionProfile? {
        let editor = SessionEditor(existing, profiles: profiles, directories: directories, initialDirectory: initialDirectory, kind: kind, localMode: localMode, defaults: defaults, proxies: proxies, manageProxies: manageProxies)
        guard let result = editor.run() else { return nil }
        if result.kind == .ssh { localSelection?(editor.selectedSSHMode, editor.targetChange) }
        titleSelection?(result.id, editor.selectedTitleMode); return result
    }
    static func preferences(_ current: Preferences, appearanceSelected: Bool = false, updatesSelected: Bool = false, storageSelected: Bool = false, storageView: StorageSettingsView? = nil, securityView: SecuritySettingsView? = nil, titleView: SessionTitleSettingsView? = nil, imagePasteView: ImagePasteSettingsControl? = nil, fileManagementView: FileManagementSettingsView? = nil, clockView: TerminalClockSettingsView? = nil, selectionView: ((NSButton, NSView) -> TerminalSelectionSettingsView)? = nil, localShortcutSelection: ((ShortcutOverride?) -> Void)? = nil, sidebarVisible: Bool = SessionSidebarPreferences.visible, sidebarSelection: ((Bool) -> Void)? = nil, visualThemeSelection: ((WorkspaceVisualTheme, Bool) -> Void)? = nil, windowSizeView: WindowSizeSettingsControl? = nil, quickHistoryView: QuickSendHistorySettingsControl? = nil, updateSettingsView: UpdateSettingsView? = nil) -> Preferences? {
        let font = NSPopUpButton()
        TerminalFontCatalog.populate(font, selected: current.fontName)
        let size = NSPopUpButton(); [11, 12, 13, 14, 15, 16, 18, 20, 24, 26].forEach { size.addItem(withTitle: String($0)) }
        size.selectItem(withTitle: String(Int(current.fontSize)))
        let history = ScrollbackSettingsControl(value: current.scrollback)
        let gpu = NSButton(checkboxWithTitle: "启用 GPU 加速", target: nil, action: nil); gpu.state = current.metal ? .on : .off
        let sidebar = NSButton(checkboxWithTitle: "展开左侧会话栏", target: nil, action: nil)
        sidebar.state = sidebarVisible ? .on : .off; sidebar.identifier = .init("settings.sessionSidebar.visible")
        sidebar.toolTip = "默认收起；记住本机选择，作为新窗口及下次启动的状态。也可使用工具栏按钮或会话列表快捷键切换。"
        let windowSize = windowSizeView ?? WindowSizeSettingsControl(currentSize: nil)
        let quickHistory = quickHistoryView ?? QuickSendHistorySettingsControl()
        let clock = clockView ?? TerminalClockSettingsView(current)
        defer { clock.dispose() }
        let zmodem = NSButton(checkboxWithTitle: "自动识别 rz/sz 文件传输", target: nil, action: nil); zmodem.state = current.autoZmodem ? .on : .off
        let autoCopy = NSButton(checkboxWithTitle: "选中终端文本后自动复制", target: nil, action: nil); autoCopy.state = current.copyOnSelect ? .on : .off
        let trimTrailing = NSButton(checkboxWithTitle: "复制时删除尾部空白", target: nil, action: nil)
        trimTrailing.state = current.copyTrimTrailingWhitespace ? .on : .off; trimTrailing.identifier = .init("settings.copy.trimTrailing")
        let trimLeading = NSButton(checkboxWithTitle: "复制时删除头部空白", target: nil, action: nil)
        trimLeading.state = current.copyTrimLeadingWhitespace ? .on : .off; trimLeading.identifier = .init("settings.copy.trimLeading")
        for control in [trimTrailing, trimLeading] { control.toolTip = "仅清理整段选中文本的边界空白（空格、制表符、换行），保留中间各行缩进；适用于手动复制和选中自动复制。" }
        let trimOptions = NSStackView(views: [trimTrailing, trimLeading]); trimOptions.spacing = 24; trimOptions.alignment = .centerY
        let selection = selectionView?(autoCopy, trimOptions) ?? TerminalSelectionSettingsView(autoCopy: autoCopy, trimOptions: trimOptions)
        let rightPaste = NSButton(checkboxWithTitle: "鼠标右键粘贴（Shift+右键保留菜单）", target: nil, action: nil); rightPaste.state = current.rightClickPaste ? .on : .off
        let previewPaste = NSButton(checkboxWithTitle: "多行粘贴先预览确认；单行直接粘贴", target: nil, action: nil); previewPaste.state = current.confirmMultilinePaste ? .on : .off
        previewPaste.identifier = .init("settings.paste.preview")
        let shortcutView = ShortcutSettingsView(settings: SessionSidebarPreferences.shortcuts(current.keyboardShortcuts))
        defer { shortcutView.dispose() }
        let appearanceView = AppearanceSettingsView(preferences: current)
        defer { appearanceView.dispose() }
        let tabs = NSTabView(frame: NSRect(x: 0, y: 0, width: 840, height: 590))
        let basic = GeneralSettingsView(font: font, size: size, history: history, gpu: gpu, sidebar: sidebar, input: [zmodem, rightPaste, previewPaste] + (imagePasteView.map { [$0] } ?? []))
        let general = NSTabViewItem(identifier: "general"); general.label = "常规"; general.view = basic; tabs.addTabViewItem(general)
        let colors = NSTabViewItem(identifier: "appearance"); colors.label = "主题与配色"; colors.view = appearanceView; tabs.addTabViewItem(colors)
        let updatesView = updateSettingsView ?? UpdateSettingsView(preferences: current)
        let updates = NSTabViewItem(identifier: "updates"); updates.label = "更新"; updates.view = updatesView; tabs.addTabViewItem(updates)
        let shortcuts = NSTabViewItem(identifier: "shortcuts"); shortcuts.label = "快捷键"; shortcuts.view = shortcutView; tabs.addTabViewItem(shortcuts)
        if let storageView {
            let storage = NSTabViewItem(identifier: "storage"); storage.label = "多设备同步"; storage.view = storageView; tabs.addTabViewItem(storage)
        }
        let selectionTab = NSTabViewItem(identifier: "selection"); selectionTab.label = "选择"; selectionTab.view = selection; tabs.addTabViewItem(selectionTab)
        let textView = TerminalTextSettingsView(current)
        let textTab = NSTabViewItem(identifier: "text"); textTab.label = "文字"; textTab.view = textView; tabs.addTabViewItem(textTab)
        let clockTab = NSTabViewItem(identifier: "clock"); clockTab.label = "时钟"; clockTab.view = clock; tabs.addTabViewItem(clockTab)
        if let securityView {
            let security = NSTabViewItem(identifier: "security"); security.label = "安全"; security.view = securityView; tabs.addTabViewItem(security)
        }
        if let titleView {
            let item = NSTabViewItem(identifier: "titles"); item.label = "标签"; item.view = titleView; tabs.addTabViewItem(item)
        }
        if let fileManagementView {
            let files = NSTabViewItem(identifier: "files"); files.label = "文件"; files.view = fileManagementView; tabs.addTabViewItem(files)
        }
        let windowPage = NSView(frame: NSRect(x: 0, y: 0, width: 820, height: 520))
        windowSize.translatesAutoresizingMaskIntoConstraints = false; windowPage.addSubview(windowSize)
        NSLayoutConstraint.activate([windowSize.topAnchor.constraint(equalTo: windowPage.topAnchor, constant: 24),
            windowSize.leadingAnchor.constraint(equalTo: windowPage.leadingAnchor, constant: 24),
            windowSize.trailingAnchor.constraint(equalTo: windowPage.trailingAnchor, constant: -24)])
        let windowTab = NSTabViewItem(identifier: "window"); windowTab.label = "窗口"; windowTab.view = windowPage; tabs.addTabViewItem(windowTab)
        let quickPage = NSView(frame: NSRect(x: 0, y: 0, width: 820, height: 520))
        quickHistory.translatesAutoresizingMaskIntoConstraints = false; quickPage.addSubview(quickHistory)
        NSLayoutConstraint.activate([quickHistory.topAnchor.constraint(equalTo: quickPage.topAnchor, constant: 24),
            quickHistory.leadingAnchor.constraint(equalTo: quickPage.leadingAnchor, constant: 24),
            quickHistory.trailingAnchor.constraint(equalTo: quickPage.trailingAnchor, constant: -24)])
        let quickTab = NSTabViewItem(identifier: "quickSend"); quickTab.label = "快速发送"; quickTab.view = quickPage; tabs.addTabViewItem(quickTab)
        let about = NSTabViewItem(identifier: "about"); about.label = "关于"; about.view = AboutSettingsView(preferences: current); tabs.addTabViewItem(about)
        if storageSelected, storageView != nil { tabs.selectTabViewItem(withIdentifier: "storage") }
        else { tabs.selectTabViewItem(at: updatesSelected ? 2 : (appearanceSelected ? 1 : 0)) }
        let dialog = SettingsWindow(tabs: tabs, appearanceView: appearanceView)
        var prefs = current
        while true {
            guard dialog.runModal() == .OK else { return nil }
            do { prefs = try updatesView.values(updating: appearanceView.values(updating: current)); prefs.keyboardShortcuts = try shortcutView.values(); prefs.scrollback = try history.value(); try storageView?.validateSelection(); try imagePasteView?.validate(); _ = try fileManagementView?.values(); _ = try selection.values(); _ = try windowSize.value(); _ = try quickHistory.value(); break }
            catch { Dialogs.message(error.localizedDescription) }
        }
        prefs.fontName = font.selectedItem?.representedObject as? String ?? ""
        prefs.fontSize = Double(size.titleOfSelectedItem ?? "13") ?? 13
        prefs.metal = gpu.state == .on; prefs.autoZmodem = zmodem.state == .on
        prefs.copyOnSelect = autoCopy.state == .on; prefs.rightClickPaste = rightPaste.state == .on; prefs.confirmMultilinePaste = previewPaste.state == .on
        prefs.copyTrimLeadingWhitespace = trimLeading.state == .on; prefs.copyTrimTrailingWhitespace = trimTrailing.state == .on
        textView.apply(to: &prefs)
        clock.apply(to: &prefs)
        localShortcutSelection?(prefs.keyboardShortcuts.overrides.removeValue(forKey: ShortcutAction.sessionSidebar.rawValue))
        sidebarSelection?(sidebar.state == .on)
        visualThemeSelection?(appearanceView.selectedVisualTheme, appearanceView.selectedSyncDockIcon)
        prefs.clamp(); return prefs
    }
    static func message(_ text: String) {
        let alert = PopupAlert(); alert.messageText = "OShell"; alert.informativeText = text; alert.runModal()
    }
    static func confirm(_ title: String, text: String, action: String, terminalOperation: Bool = false) -> Bool {
        let alert = terminalOperation ? PopupAlert.terminalOperation() : PopupAlert(); alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: action); alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }
    static func confirmTabClose(_ title: String, text: String) -> Bool {
        guard SessionTitleSettings.shouldConfirmTabClose else { return true }
        let alert = PopupAlert.terminalOperation()
        alert.messageText = title
        alert.informativeText = text + "\n\n可在“设置 → 标签 → 关闭标签前确认”中重新开启提示。"
        alert.addButton(withTitle: "关闭"); alert.addButton(withTitle: "取消")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "以后关闭标签和分屏不再提示"
        alert.suppressionButton?.identifier = .init("tabs.suppressCloseConfirmation")
        alert.suppressionButton?.state = .off
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        if alert.suppressionButton?.state == .on {
            do {
                // Load after confirmation so changes from other windows are preserved.
                var settings = try SessionTitleSettings.load()
                settings.confirmTabClose = false
                try settings.save()
            } catch {
                message("未能保存“不再提示”设置，本次仍会关闭，下次关闭时仍会提示。\n" + error.localizedDescription)
            }
        }
        return true
    }
}
