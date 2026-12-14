// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

struct QuickSendEntry: Equatable {
    var text: String
    var appendReturn: Bool
}

private final class EarlierQuickSendMenu: NSMenu {
    let beforeID: Int64
    init(before id: Int64) { beforeID = id; super.init(title: "更早的历史") }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private final class QuickSendEditor: CommandTextView {
    var onMultiline: ((String) -> Void)?
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let text = (insertString as? NSAttributedString)?.string ?? (insertString as? String)
        if let text, InputText.isMultiline(text) { onMultiline?(text); return }
        super.insertText(insertString, replacementRange: replacementRange)
    }
    override func paste(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string), InputText.isMultiline(text) { onMultiline?(text); return }
        super.paste(sender)
    }
}

private final class QuickSendCell: NSTextFieldCell {
    private lazy var editor: QuickSendEditor = {
        let value = QuickSendEditor(frame: .zero, textContainer: nil); value.isFieldEditor = true; value.isRichText = false; value.importsGraphics = false; return value
    }()
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor.onMultiline = { [weak controlView] text in (controlView as? QuickSendField)?.onMultiline?(text) }
        return editor
    }
}
private final class QuickSendField: NSTextField {
    var onMultiline: ((String) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    override class var cellClass: AnyClass? { get { QuickSendCell.self } set {} }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            if let editor = currentEditor() as? NSTextView {
                let theme = WorkspaceVisualThemePreferences.current
                let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                editor.insertionPointColor = theme == .classic ? .labelColor : theme.readableAccentColor(dark: dark)
            }
            onFocusChanged?(true)
        }
        return ok
    }
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocusChanged?(false)
    }
}

private final class QuickSendInputWell: NSView {
    var isFocused = false { didSet { if oldValue != isFocused { needsDisplay = true } } }
    var isBroadcasting = false { didSet { if oldValue != isBroadcasting { needsDisplay = true } } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        (theme.insetWellSurface(dark: dark) ?? .textBackgroundColor).setFill()
        path.fill()
        let border: NSColor
        if isFocused {
            border = theme.accentColor.withAlphaComponent(dark ? 0.72 : 0.65)
        } else if isBroadcasting {
            border = theme.accentColor.withAlphaComponent(dark ? 0.45 : 0.40)
        } else {
            border = theme.dividerColor(dark: dark)
        }
        border.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

final class QuickSendScopePopUp: NSPopUpButton {
    var isBroadcasting = false { didSet { if oldValue != isBroadcasting { needsDisplay = true } } }
    private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area; super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic else { super.draw(dirtyRect); return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let rect = NSRect(x: 0.5, y: floor((bounds.height - 24) / 2) + 0.5, width: max(4, bounds.width - 1), height: 23)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        if isBroadcasting {
            theme.accentColor.withAlphaComponent(isHighlighted ? 0.22 : (dark ? 0.14 : 0.10)).setFill()
        } else {
            let base = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
            (isHighlighted || isHovered ? (base.blended(withFraction: 0.10, of: dark ? .white : .black) ?? base) : base).setFill()
        }
        path.fill()
        let border = isBroadcasting
            ? theme.accentColor.withAlphaComponent(dark ? 0.45 : 0.35)
            : (isHovered || isHighlighted ? theme.accentColor.withAlphaComponent(0.28) : theme.dividerColor(dark: dark))
        border.setStroke(); path.lineWidth = 1; path.stroke()

        let caption = menu?.items.first?.title ?? title
        let fg = isBroadcasting ? theme.readableAccentColor(dark: dark) : theme.primaryTextColor(dark: dark)
        let labelFont = NSFont.systemFont(ofSize: 11.5, weight: isBroadcasting ? .semibold : .medium)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        let textHeight = ceil((caption as NSString).size(withAttributes: [.font: labelFont]).height)
        let textRect = NSRect(x: rect.minX + 9, y: rect.midY - textHeight / 2, width: max(0, rect.width - 26), height: textHeight)
        (caption as NSString).draw(in: textRect, withAttributes: [.font: labelFont, .foregroundColor: fg, .paragraphStyle: paragraph])

        let cx = rect.maxX - 10, cy = rect.midY + 0.5
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: cx - 3, y: cy - 1.5))
        chevron.line(to: NSPoint(x: cx, y: cy + 1.5))
        chevron.line(to: NSPoint(x: cx + 3, y: cy - 1.5))
        chevron.lineWidth = 1.3; chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round
        (isBroadcasting ? fg : theme.secondaryTextColor(dark: dark)).setStroke()
        chevron.stroke()
    }
}

final class QuickSendHistoryPopUp: NSPopUpButton {
    private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area; super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic else { super.draw(dirtyRect); return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let rect = NSRect(x: 0.5, y: floor((bounds.height - 24) / 2) + 0.5, width: max(4, bounds.width - 1), height: 23)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        let base = theme.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
        (isHighlighted || isHovered ? (base.blended(withFraction: 0.10, of: dark ? .white : .black) ?? base) : base).setFill()
        path.fill()
        let border = (isHovered || isHighlighted) ? theme.accentColor.withAlphaComponent(0.28) : theme.dividerColor(dark: dark)
        border.setStroke(); path.lineWidth = 1; path.stroke()

        let tint = (isHovered || isHighlighted) ? theme.primaryTextColor(dark: dark) : theme.secondaryTextColor(dark: dark)
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium).applying(.init(paletteColors: [tint]))
        if let symbol = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            let iconRect = NSRect(x: rect.minX + 6, y: rect.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height)
            symbol.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let cx = rect.maxX - 8.5, cy = rect.midY + 0.5
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: cx - 2.4, y: cy - 1.2))
        chevron.line(to: NSPoint(x: cx, y: cy + 1.3))
        chevron.line(to: NSPoint(x: cx + 2.4, y: cy - 1.2))
        chevron.lineWidth = 1.2; chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round
        tint.setStroke(); chevron.stroke()
    }
}

private final class QuickSendSubmitButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        let theme = WorkspaceVisualThemePreferences.current
        guard theme != .classic else { super.draw(dirtyRect); return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let rect = NSRect(x: 0.5, y: floor((bounds.height - 24) / 2) + 0.5, width: max(4, bounds.width - 1), height: 23)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        let fill: NSColor
        if !isEnabled {
            fill = (theme.elevatedControlSurface(dark: dark) ?? .quaternaryLabelColor).withAlphaComponent(0.65)
        } else if isHighlighted {
            let base = theme.primaryActionFill(dark: dark)
            fill = base.blended(withFraction: 0.18, of: .black) ?? base
        } else {
            fill = theme.primaryActionFill(dark: dark)
        }
        fill.setFill(); path.fill()
        if isEnabled {
            NSColor.white.withAlphaComponent(dark ? 0.16 : 0.22).setStroke()
            path.lineWidth = 0.75; path.stroke()
        } else {
            theme.dividerColor(dark: dark).setStroke()
            path.lineWidth = 1; path.stroke()
        }
        let fg = isEnabled ? theme.accentForegroundColor(dark: dark) : theme.secondaryTextColor(dark: dark).withAlphaComponent(0.55)
        let labelFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let textSize = (title as NSString).size(withAttributes: [.font: labelFont])
        let textRect = NSRect(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2, width: ceil(textSize.width) + 2, height: ceil(textSize.height))
        (title as NSString).draw(in: textRect, withAttributes: [.font: labelFont, .foregroundColor: fg])
    }
}

final class QuickSendBar: InterfaceSurfaceView, NSTextFieldDelegate, NSMenuDelegate {
    private let input = QuickSendField()
    private let inputWell = QuickSendInputWell()
    private let topDivider = ThemedDividerView()
    var field: NSTextField { input }
    let scopeButton = QuickSendScopePopUp(frame: .zero, pullsDown: true)
    let historyButton = QuickSendHistoryPopUp(frame: .zero, pullsDown: true)
    private let sendButton = QuickSendSubmitButton(title: "发送", target: nil, action: nil)
    private(set) var history = [QuickSendEntry]()
    private let historyStore: QuickSendHistoryStore
    private var historyObserver: NSObjectProtocol?
    private var historyError: String?
    private var saved = [QuickCommand]()
    private var appendReturn = true
    private var historyID: Int64?, historyDraft = QuickSendEntry(text: "", appendReturn: true)
    var onScope: ((QuickSendScope) -> Void)?
    var onSend: ((QuickSendEntry) -> Bool)?
    var onMultiline: ((QuickSendEntry) -> Void)?
    var onManage: (() -> Void)?
    var onEscape: (() -> Void)?

    override convenience init(frame: NSRect) { self.init(frame: frame, historyStore: .shared) }
    init(frame: NSRect, historyStore: QuickSendHistoryStore) {
        self.historyStore = historyStore
        super.init(frame: frame)
        clipsToBounds = true
        refreshHistory()
        historyObserver = NotificationCenter.default.addObserver(forName: QuickSendHistoryStore.didChange, object: nil, queue: .main) { [weak self] note in
            guard let self, let store = note.object as? QuickSendHistoryStore, store.url == self.historyStore.url else { return }
            self.historyID = nil; self.refreshHistory()
        }
        scopeButton.bezelStyle = .rounded; scopeButton.setAccessibilityLabel("快速发送范围")
        input.placeholderString = "输入命令，回车发送；右侧选择历史或快速命令"
        input.font = .monospacedSystemFont(ofSize: 12, weight: .regular); input.delegate = self
        input.cell?.usesSingleLineMode = true; input.setAccessibilityLabel("快速发送命令")
        input.onFocusChanged = { [weak self] focused in self?.inputWell.isFocused = focused }
        input.onMultiline = { [weak self] text in
            guard let self else { return }
            // Preserve the existing draft and replace only the selected text.
            let editor = self.input.currentEditor() as? NSTextView
            let original = self.input.stringValue as NSString
            let selection = editor?.selectedRange() ?? NSRange(location: original.length, length: 0)
            let range = NSIntersectionRange(selection, NSRange(location: 0, length: original.length))
            let combined = original.replacingCharacters(in: range, with: text)
            self.onMultiline?(QuickSendEntry(text: combined, appendReturn: self.appendReturn))
        }
        historyButton.bezelStyle = .texturedRounded; historyButton.setAccessibilityLabel("命令历史与快速命令")
        historyButton.imagePosition = .imageOnly
        historyButton.toolTip = "选择只填入，不立即发送；↑↓ 浏览历史。本机保存，重启保留；保留条数可在设置 → 快速发送中调整。"
        let menu = NSMenu(); menu.delegate = self; historyButton.menu = menu
        sendButton.bezelStyle = .rounded; sendButton.target = self; sendButton.action = #selector(submit)
        for view in [topDivider, inputWell, scopeButton, input, historyButton, sendButton] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            topDivider.topAnchor.constraint(equalTo: topAnchor), topDivider.leadingAnchor.constraint(equalTo: leadingAnchor), topDivider.trailingAnchor.constraint(equalTo: trailingAnchor), topDivider.heightAnchor.constraint(equalToConstant: 1),
            scopeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), scopeButton.centerYAnchor.constraint(equalTo: centerYAnchor), scopeButton.widthAnchor.constraint(equalToConstant: 184), scopeButton.heightAnchor.constraint(equalToConstant: 24),
            inputWell.leadingAnchor.constraint(equalTo: scopeButton.trailingAnchor, constant: 6), inputWell.trailingAnchor.constraint(equalTo: historyButton.leadingAnchor, constant: -6), inputWell.centerYAnchor.constraint(equalTo: centerYAnchor), inputWell.heightAnchor.constraint(equalToConstant: 24),
            input.leadingAnchor.constraint(equalTo: inputWell.leadingAnchor, constant: 7), input.trailingAnchor.constraint(equalTo: inputWell.trailingAnchor, constant: -7), input.centerYAnchor.constraint(equalTo: inputWell.centerYAnchor), input.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            historyButton.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -6), historyButton.centerYAnchor.constraint(equalTo: centerYAnchor), historyButton.widthAnchor.constraint(equalToConstant: 38), historyButton.heightAnchor.constraint(equalToConstant: 24),
            sendButton.centerYAnchor.constraint(equalTo: centerYAnchor), sendButton.widthAnchor.constraint(equalToConstant: 56), sendButton.heightAnchor.constraint(equalToConstant: 24), sendButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        ])
        applyVisualTheme()
        update(scope: .current, ready: [], skipped: 0, commands: [])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let historyObserver { NotificationCenter.default.removeObserver(historyObserver) } }

    func update(scope: QuickSendScope, ready: [TerminalPane], skipped: Int, commands: [QuickCommand], groupContext: String? = nil) {
        saved = commands
        let menu = NSMenu(); menu.autoenablesItems = false
        let title: String
        if scope == .currentGroup { title = "当前分组 · " + (groupContext ?? "无") }
        else if scope == .selectedGroups { title = "选择分组" }
        else { title = scope == .selected ? "已选会话" : scope.title.replacingOccurrences(of: "（本窗口）", with: "") }
        menu.addItem(withTitle: "\(title) · \(ready.count)", action: nil, keyEquivalent: "")
        for value in QuickSendScope.allCases {
            let item = menu.addItem(withTitle: value.title, action: #selector(chooseScope(_:)), keyEquivalent: "")
            item.target = self; item.tag = value.rawValue; item.state = value == scope ? .on : .off
        }
        scopeButton.menu = menu
        scopeButton.cell?.lineBreakMode = .byTruncatingTail
        let broadcasting = ready.count > 1
        scopeButton.isBroadcasting = broadcasting
        inputWell.isBroadcasting = broadcasting
        let theme = WorkspaceVisualThemePreferences.current
        topDivider.customColor = (broadcasting && theme != .classic) ? theme.accentColor.withAlphaComponent(0.55) : nil
        scopeButton.contentTintColor = broadcasting ? (theme == .classic ? .systemOrange : theme.dynamicReadableAccent) : nil
        scopeButton.toolTip = (groupContext.map { "目标分组：" + $0 + "\n" } ?? "") + "实际接收 \(ready.count) 个终端会话" + (scope == .selected && ready.isEmpty ? "；请重新选择目标会话" : "") + (scope == .selectedGroups && ready.isEmpty ? "；请检查所选分组及会话状态" : "") + (skipped > 0 ? "，跳过 \(skipped) 个登录、传输、交互式本机工具运行中或已关闭的标签" : "") + "\n" + ready.map { "\($0.title) · \($0.profile.name)" + ($0.ended ? " · 已断开（本地输入）" : "") }.joined(separator: "\n")
        sendButton.isEnabled = !ready.isEmpty
        scopeButton.needsDisplay = true; sendButton.needsDisplay = true
        if historyButton.menu?.items.isEmpty != false { rebuildHistoryMenu() }
    }
    func fill(_ entry: QuickSendEntry) {
        if InputText.isMultiline(entry.text) { onMultiline?(entry); return }
        appendReturn = entry.appendReturn; historyID = nil
        input.stringValue = entry.text; input.currentEditor()?.string = entry.text
        sendButton.toolTip = appendReturn ? "发送命令并回车" : "发送内容，不追加回车"
        window?.makeFirstResponder(input); (input.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: (entry.text as NSString).length, length: 0))
    }
    @objc func submit() {
        let entry = QuickSendEntry(text: input.stringValue, appendReturn: appendReturn)
        guard onSend?(entry) == true else { return }
        remember(entry); input.stringValue = ""; input.currentEditor()?.string = ""; appendReturn = true; historyID = nil
    }
    func remember(_ entry: QuickSendEntry) {
        do { try historyStore.remember(entry) }
        catch { Dialogs.message("命令已发送，但历史记录未保存。\n" + error.localizedDescription) }
    }
    private func refreshHistory() {
        do { history = try historyStore.page().records.map(\.entry); historyError = nil }
        catch { history = []; historyError = error.localizedDescription }
    }
    func controlTextDidChange(_ obj: Notification) { historyID = nil }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { if !textView.hasMarkedText() { submit() }; return !textView.hasMarkedText() }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { onEscape?(); return true }
        if [#selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:))].contains(commandSelector), !textView.hasMarkedText() {
            browseHistory(older: commandSelector == #selector(NSResponder.moveUp(_:))); return true
        }
        return false
    }
    func browseHistory(older: Bool) {
        if historyID == nil { guard older else { return }; historyDraft = QuickSendEntry(text: input.stringValue, appendReturn: appendReturn) }
        do {
            if let record = try historyStore.neighbor(of: historyID, older: older) {
                fill(record.entry); historyID = record.id
            } else if !older { fill(historyDraft) }
        } catch { Dialogs.message(error.localizedDescription) }
    }
    @objc private func chooseScope(_ sender: NSMenuItem) { if let scope = QuickSendScope(rawValue: sender.tag) { onScope?(scope) } }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if let earlier = menu as? EarlierQuickSendMenu {
            menu.removeAllItems(); populateHistory(menu, before: earlier.beforeID)
        } else { rebuildHistoryMenu() }
    }
    private func addEntry(_ title: String, entry: QuickSendEntry, to menu: NSMenu) {
        let item = menu.addItem(withTitle: String(title.prefix(100)), action: #selector(chooseEntry(_:)), keyEquivalent: "")
        item.target = self; item.representedObject = entry; item.toolTip = entry.text
    }
    private func populateHistory(_ menu: NSMenu, before id: Int64 = .max) {
        menu.autoenablesItems = false
        do {
            let page = try historyStore.page(before: id)
            for record in page.records { addEntry(record.entry.text, entry: record.entry, to: menu) }
            if page.records.isEmpty { menu.addItem(withTitle: "暂无历史命令", action: nil, keyEquivalent: "").isEnabled = false }
            if page.hasMore, let last = page.records.last {
                let more = menu.addItem(withTitle: "更早的历史", action: nil, keyEquivalent: "")
                let submenu = EarlierQuickSendMenu(before: last.id); submenu.delegate = self; more.submenu = submenu
            }
        } catch { menu.addItem(withTitle: "历史读取失败：" + error.localizedDescription, action: nil, keyEquivalent: "").isEnabled = false }
    }
    func rebuildHistoryMenu() {
        guard let menu = historyButton.menu else { return }; menu.removeAllItems()
        menu.autoenablesItems = false; refreshHistory()
        let topItem = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        let historySymbol = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: "命令历史与快速命令")
        topItem.image = historySymbol?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular)) ?? historySymbol
        topItem.image?.isTemplate = true
        for group in Set(saved.map(\.group)).sorted() {
            let root = NSMenuItem(title: group.isEmpty ? "快速命令" : "快速命令 / " + group, action: nil, keyEquivalent: "")
            let submenu = NSMenu(); root.submenu = submenu; menu.addItem(root)
            for command in saved.filter({ $0.group == group }) { addEntry(command.name, entry: QuickSendEntry(text: command.text, appendReturn: command.appendReturn), to: submenu) }
        }
        let header = menu.addItem(withTitle: "命令历史（本机保存）", action: nil, keyEquivalent: ""); header.isEnabled = false
        populateHistory(menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "快速命令管理器…", action: #selector(manage), keyEquivalent: "").target = self
        let clear = menu.addItem(withTitle: "清空历史", action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self; clear.isEnabled = !history.isEmpty && historyError == nil
        clear.toolTip = "清空本机所有窗口的命令历史；重启后也不会恢复。"
    }
    func applyVisualTheme(_ theme: WorkspaceVisualTheme = WorkspaceVisualThemePreferences.current) {
        surfaceColor = theme.dynamicToolbarSurface
        needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyVisualTheme()
    }
    @objc func chooseEntry(_ sender: NSMenuItem) { if let entry = sender.representedObject as? QuickSendEntry { fill(entry) } }
    @objc private func manage() { onManage?() }
    @objc private func clearHistory() {
        do { try historyStore.clear(); rebuildHistoryMenu() }
        catch { Dialogs.message("未能清空命令历史。\n" + error.localizedDescription) }
    }
}
