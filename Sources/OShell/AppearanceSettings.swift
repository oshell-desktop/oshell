// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import UniformTypeIdentifiers
import SwiftTerm
import OShellCore

enum ApplicationAppearance {
    static var theme = InterfaceTheme.system
    static var appearance: NSAppearance? {
        switch theme { case .system: return nil; case .light: return NSAppearance(named: .aqua); case .dark: return NSAppearance(named: .darkAqua) }
    }
    static func apply(_ value: InterfaceTheme) {
        theme = value
        NSApp.appearance = appearance
        NSApp.windows.filter { $0.parent == nil }.forEach { PopupPresentation.applyAppearance(appearance, to: $0) }
    }
}

extension TerminalColorScheme {
    func apply(to terminal: TerminalView) {
        guard (try? validate()) != nil else { return }
        terminal.nativeBackgroundColor = NSColor(hex: background)!
        terminal.nativeForegroundColor = NSColor(hex: foreground)!
        terminal.caretColor = NSColor(hex: cursor)!
        terminal.caretTextColor = NSColor(hex: cursorText)!
        terminal.selectedTextBackgroundColor = NSColor(hex: selection)!
        terminal.selectedTextForegroundColor = NSColor(hex: selectionText)!
        terminal.installColors(ansi.map {
            let value = UInt32($0.dropFirst(), radix: 16)!
            return SwiftTerm.Color(red8: UInt16(value >> 16 & 255), green8: UInt16(value >> 8 & 255), blue8: UInt16(value & 255))
        })
    }
}

/// Interactive 6-card visual theme selector strip showing each theme's live icon,
/// miniature workspace surface preview (toolbar / sidebar / terminal / accent), and title.
final class VisualThemeCardStripView: NSControl {
    var selectedTheme: WorkspaceVisualTheme = WorkspaceVisualThemePreferences.current {
        didSet {
            if oldValue != selectedTheme {
                needsDisplay = true
            }
        }
    }
    var onSelectTheme: ((WorkspaceVisualTheme) -> Void)?

    private var hoveredIndex: Int? {
        didSet {
            if oldValue != hoveredIndex {
                needsDisplay = true
            }
        }
    }
    private var pressedIndex: Int? {
        didSet {
            if oldValue != pressedIndex {
                needsDisplay = true
            }
        }
    }
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("appearance.visualThemeCards")
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("工作区主题卡片选择器")
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private let themes = WorkspaceVisualTheme.allCases
    private let cardGap: CGFloat = 8

    func cardRect(at index: Int) -> NSRect {
        let count = CGFloat(themes.count)
        let totalGap = cardGap * max(0, count - 1)
        let cardWidth = floor((bounds.width - totalGap) / count)
        let x = CGFloat(index) * (cardWidth + cardGap)
        let w = index == themes.count - 1 ? max(0, bounds.width - x) : cardWidth
        return NSRect(x: x, y: 0, width: w, height: bounds.height)
    }

    private func cardIndex(at point: NSPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        return themes.indices.first { cardRect(at: $0).contains(point) }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        hoveredIndex = cardIndex(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let startIdx = cardIndex(at: convert(event.locationInWindow, from: nil))
        guard let startIdx else { return }
        pressedIndex = startIdx
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = convert(next.locationInWindow, from: nil)
            inside = cardRect(at: startIdx).insetBy(dx: -4, dy: -4).contains(p)
            pressedIndex = (inside && next.type != .leftMouseUp) ? startIdx : nil
            if next.type == .leftMouseUp { break }
        }
        pressedIndex = nil
        if inside {
            let picked = themes[startIdx]
            selectedTheme = picked
            onSelectTheme?(picked)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let uiTheme = WorkspaceVisualThemePreferences.current
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua

        for (index, item) in themes.enumerated() {
            let rect = cardRect(at: index).insetBy(dx: 0.5, dy: 0.5)
            guard rect.width > 12, rect.height > 12 else { continue }
            let isSelected = item == selectedTheme
            let isHovered = hoveredIndex == index
            let isPressed = pressedIndex == index

            let cardPath = NSBezierPath(roundedRect: rect, xRadius: 7.5, yRadius: 7.5)
            let baseCardFill: NSColor
            if uiTheme == .classic {
                baseCardFill = NSColor.controlBackgroundColor
            } else {
                baseCardFill = uiTheme.cardSurface(dark: dark) ?? .controlBackgroundColor
            }

            if isSelected {
                let tinted = baseCardFill.blended(withFraction: dark ? 0.16 : 0.10, of: item.accentColor) ?? baseCardFill
                tinted.setFill()
            } else if isPressed {
                (baseCardFill.blended(withFraction: 0.12, of: item.accentColor) ?? baseCardFill).setFill()
            } else if isHovered {
                (baseCardFill.blended(withFraction: 0.06, of: dark ? .white : .black) ?? baseCardFill).setFill()
            } else {
                baseCardFill.setFill()
            }
            cardPath.fill()

            let borderColor: NSColor
            let borderWidth: CGFloat
            if isSelected {
                borderColor = item.accentColor.withAlphaComponent(dark ? 0.88 : 0.80)
                borderWidth = 1.5
            } else if isHovered {
                borderColor = item.accentColor.withAlphaComponent(dark ? 0.44 : 0.36)
                borderWidth = 1.0
            } else if uiTheme == .classic {
                borderColor = NSColor.separatorColor
                borderWidth = 1.0
            } else {
                borderColor = uiTheme.dividerColor(dark: dark)
                borderWidth = 1.0
            }
            borderColor.setStroke()
            cardPath.lineWidth = borderWidth
            cardPath.stroke()

            // Top-left: live rendered theme app icon (20x20)
            let icon = WorkspaceThemeIcon.image(for: item, localTerminal: false, size: 44)
            let iconRect = NSRect(x: rect.minX + 8, y: rect.maxY - 26, width: 19, height: 19)
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)

            // Top-right: miniature workspace layout preview chip (40x18)
            let sampleDark = item != .alabasterInk
            let topColor: NSColor
            let sideColor: NSColor
            let canvasColor: NSColor
            if item == .classic {
                topColor = WorkspaceVisualTheme.hex(0x25282D)
                sideColor = WorkspaceVisualTheme.hex(0x1E2126)
                canvasColor = WorkspaceVisualTheme.hex(0x11151A)
            } else {
                topColor = item.toolbarSurface(dark: sampleDark) ?? .darkGray
                sideColor = item.sidebarSurface(dark: sampleDark) ?? topColor
                canvasColor = item.recommendedTerminalScheme.flatMap { NSColor(hex: $0.background) } ?? (item.insetWellSurface(dark: sampleDark) ?? .black)
            }
            let chipRect = NSRect(x: rect.maxX - 48, y: rect.maxY - 25.5, width: 40, height: 18)
            NSGraphicsContext.saveGraphicsState()
            let chipClip = NSBezierPath(roundedRect: chipRect, xRadius: 4, yRadius: 4)
            chipClip.addClip()
            canvasColor.setFill()
            chipRect.fill()
            // Mini sidebar on left
            sideColor.setFill()
            NSRect(x: chipRect.minX, y: chipRect.minY, width: 12, height: chipRect.height - 5).fill()
            // Mini top header bar
            topColor.setFill()
            NSRect(x: chipRect.minX, y: chipRect.maxY - 5, width: chipRect.width, height: 5).fill()
            // Mini accent tab/cursor highlight
            item.accentColor.setFill()
            NSRect(x: chipRect.minX + 14, y: chipRect.maxY - 7, width: 11, height: 1.8).fill()
            NSBezierPath(ovalIn: NSRect(x: chipRect.minX + 3, y: chipRect.maxY - 3.8, width: 2.5, height: 2.5)).fill()
            NSGraphicsContext.restoreGraphicsState()
            (sampleDark ? NSColor.white.withAlphaComponent(0.16) : WorkspaceVisualTheme.hex(0x1B1E23).withAlphaComponent(0.18)).setStroke()
            chipClip.lineWidth = 0.75
            chipClip.stroke()

            // Bottom row: accent indicator dot + theme shortName
            let dotSize: CGFloat = isSelected ? 6 : 5
            let dotColor = isSelected ? item.readableAccentColor(dark: dark) : item.accentColor.withAlphaComponent(0.82)
            dotColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.minX + 8.5, y: rect.minY + 8.5 - dotSize / 2 + 1, width: dotSize, height: dotSize)).fill()

            let titleFont = NSFont.systemFont(ofSize: 11, weight: isSelected ? .semibold : .medium)
            let titleColor: NSColor
            if uiTheme == .classic {
                titleColor = isSelected ? .labelColor : .secondaryLabelColor
            } else {
                titleColor = isSelected ? uiTheme.primaryTextColor(dark: dark) : uiTheme.secondaryTextColor(dark: dark)
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let textHeight = ceil((item.shortName as NSString).size(withAttributes: [.font: titleFont]).height)
            let textRect = NSRect(
                x: rect.minX + 17.5,
                y: rect.minY + 3.5,
                width: max(10, rect.width - 23),
                height: textHeight
            )
            (item.shortName as NSString).draw(
                in: textRect,
                withAttributes: [
                    .font: titleFont,
                    .foregroundColor: titleColor,
                    .paragraphStyle: paragraph
                ]
            )
        }
    }
}

/// Edits a local draft. The terminal preview has no PTY or network connection.
final class AppearanceSettingsView: NSView {
    let visualTheme = NSPopUpButton()
    let visualThemeCards = VisualThemeCardStripView(frame: .zero)
    let applyThemePaletteButton = ActionButton("套用配套配色", action: {})
    let syncDockIcon = NSButton(checkboxWithTitle: "联动 Dock 与欢迎页图标", target: nil, action: nil)
    private let themeIconPreview = NSImageView()
    private let visualThemeSummary = NSTextField(labelWithString: "")
    let theme = NSPopUpButton(), schemes = NSPopUpButton(), name = NSTextField()
    let preview = TerminalView(frame: .zero, font: .monospacedSystemFont(ofSize: 12, weight: .regular))
    let deleteButton = ActionButton("删除自定义", action: {}), copyButton = ActionButton("复制为自定义", action: {})
    private let note = NSTextField(labelWithString: "修改预设颜色会自动创建自定义副本；应用后更新全部终端，取消则不保存。")
    private(set) var wells = [NSColorWell]()
    private(set) var custom: [TerminalColorScheme]
    private(set) var selectedID: String
    var allSchemes: [TerminalColorScheme] { TerminalColorScheme.presets + custom }
    var selected: TerminalColorScheme { allSchemes.first { $0.id == selectedID } ?? TerminalColorScheme.presets[0] }
    var onThemeChanged: (() -> Void)?
    var selectedTheme: InterfaceTheme { InterfaceTheme.allCases[theme.indexOfSelectedItem] }
    var selectedVisualTheme: WorkspaceVisualTheme {
        let index = visualTheme.indexOfSelectedItem
        return WorkspaceVisualTheme.allCases.indices.contains(index) ? WorkspaceVisualTheme.allCases[index] : .classic
    }
    var selectedSyncDockIcon: Bool { syncDockIcon.state == .on }
    private var loading = false
    init(preferences: Preferences) {
        custom = preferences.customColorSchemes; selectedID = preferences.colorScheme.id
        super.init(frame: NSRect(x: 0, y: 0, width: 820, height: 590))

        visualTheme.addItems(withTitles: WorkspaceVisualTheme.allCases.map(\.title))
        visualTheme.selectItem(at: WorkspaceVisualTheme.allCases.firstIndex(of: WorkspaceVisualThemePreferences.current) ?? 0)
        visualTheme.target = self; visualTheme.action = #selector(visualThemeChanged)
        visualTheme.identifier = .init("appearance.visualTheme"); visualTheme.setAccessibilityLabel("工作区极简主题")

        applyThemePaletteButton.title = "套用配套配色"; applyThemePaletteButton.bezelStyle = .rounded
        applyThemePaletteButton.target = self; applyThemePaletteButton.action = #selector(applyRecommendedPalette)
        applyThemePaletteButton.identifier = .init("appearance.applyThemePalette")
        applyThemePaletteButton.toolTip = "将该工作区主题对应的终端 16 色与深/浅外观填入下方草稿（点击应用后生效）"

        syncDockIcon.state = WorkspaceVisualThemePreferences.syncDockIcon ? .on : .off
        syncDockIcon.identifier = .init("appearance.syncDockIcon")
        syncDockIcon.font = .systemFont(ofSize: 12)
        syncDockIcon.toolTip = "仅影响本机运行期 Dock 图标和欢迎页图标，不修改多设备同步配置。"

        themeIconPreview.imageScaling = .scaleProportionallyUpOrDown
        themeIconPreview.identifier = .init("appearance.themeIconPreview")
        visualThemeSummary.font = .systemFont(ofSize: 11); visualThemeSummary.textColor = .secondaryLabelColor
        visualThemeSummary.lineBreakMode = .byTruncatingTail

        theme.addItems(withTitles: InterfaceTheme.allCases.map(\.title)); theme.selectItem(at: InterfaceTheme.allCases.firstIndex(of: preferences.interfaceTheme) ?? 0)
        theme.target = self; theme.action = #selector(themeChanged); theme.setAccessibilityLabel("界面主题")
        schemes.target = self; schemes.action = #selector(schemeChanged); schemes.setAccessibilityLabel("终端配色方案")
        name.placeholderString = "自定义方案名称"; name.setAccessibilityLabel("自定义配色名称")
        for (button, title, action) in [(copyButton, "复制为自定义", #selector(copyScheme)), (deleteButton, "删除自定义", #selector(deleteScheme))] {
            button.title = title; button.target = self; button.action = action; button.bezelStyle = .rounded
        }
        let importButton = ActionButton("导入…", target: self, action: #selector(importScheme))
        let exportButton = ActionButton("导出…", target: self, action: #selector(exportScheme))
        func label(_ text: String, _ frame: NSRect) {
            let value = NSTextField(labelWithString: text); value.font = .systemFont(ofSize: 11); value.frame = frame; addSubview(value)
        }

        // Top section: Local Workspace Visual Theme (5 minimalist themes + classic)
        visualThemeCards.selectedTheme = WorkspaceVisualThemePreferences.current
        visualThemeCards.onSelectTheme = { [weak self] picked in
            guard let self, let idx = WorkspaceVisualTheme.allCases.firstIndex(of: picked) else { return }
            self.visualTheme.selectItem(at: idx)
            self.visualThemeChanged()
        }

        label("工作区风格", NSRect(x: 18, y: 556, width: 80, height: 18))
        themeIconPreview.frame = NSRect(x: 100, y: 549, width: 30, height: 30)
        visualTheme.frame = NSRect(x: 138, y: 550, width: 312, height: 28)
        applyThemePaletteButton.frame = NSRect(x: 458, y: 549, width: 120, height: 30)
        syncDockIcon.frame = NSRect(x: 590, y: 554, width: 206, height: 20)
        visualThemeCards.frame = NSRect(x: 18, y: 495, width: 778, height: 48)
        visualThemeSummary.frame = NSRect(x: 18, y: 473, width: 778, height: 16)
        let themeDivider = ThemedDividerView(frame: NSRect(x: 18, y: 467, width: 778, height: 1))

        label("界面主题", NSRect(x: 18, y: 440, width: 80, height: 18)); theme.frame = NSRect(x: 100, y: 433, width: 190, height: 28)
        label("终端配色", NSRect(x: 316, y: 440, width: 80, height: 18)); schemes.frame = NSRect(x: 397, y: 433, width: 399, height: 28)
        name.frame = NSRect(x: 18, y: 399, width: 300, height: 26)
        copyButton.frame = NSRect(x: 325, y: 396, width: 137, height: 30); deleteButton.frame = NSRect(x: 463, y: 396, width: 129, height: 30)
        importButton.frame = NSRect(x: 616, y: 396, width: 86, height: 30); exportButton.frame = NSRect(x: 710, y: 396, width: 86, height: 30)
        for (index, title) in ["终端背景", "默认文字", "输入光标", "光标下文字", "选区背景", "选中文字"].enumerated() {
            let x = CGFloat(18 + index * 130)
            label(title, NSRect(x: x, y: 372, width: 112, height: 18))
            addWell(index, title: title, frame: NSRect(x: x, y: 343, width: 112, height: 26))
        }
        let ansiExamples = ["面板底色", "错误提示", "成功提示", "警告提示", "目录名称", "关键字", "符号链接", "普通输出"]
        label("ANSI 用途示例（实际用色由终端程序决定）", NSRect(x: 18, y: 319, width: 778, height: 18))
        for (row, style) in ["标准", "明亮"].enumerated() {
            let y: CGFloat = row == 0 ? 298 : 240
            for (column, purpose) in ansiExamples.enumerated() {
                let x = CGFloat(18 + column * 98), title = style + " · " + purpose
                label(title, NSRect(x: x, y: y, width: 90, height: 18))
                addWell(6 + row * 8 + column, title: title, frame: NSRect(x: x, y: y - 29, width: 88, height: 26))
            }
        }
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor; note.frame = NSRect(x: 18, y: 186, width: 778, height: 18)
        preview.frame = NSRect(x: 18, y: 14, width: 778, height: 166); preview.wantsLayer = true
        preview.layer?.cornerRadius = 8; preview.layer?.masksToBounds = true
        preview.layer?.borderWidth = 1; preview.layer?.borderColor = WorkspaceVisualThemePreferences.current.dividerColor(dark: true).cgColor
        preview.toolTip = "预览基础颜色及 ANSI 色板。远端程序的真彩色与突出显示集使用各自指定的颜色。"
        // Preview uses the actual ANSI renderer, without process creation.
        [themeIconPreview, visualTheme, visualThemeCards, applyThemePaletteButton, syncDockIcon, visualThemeSummary, themeDivider, theme, schemes, name, copyButton, deleteButton, importButton, exportButton, note, preview].forEach(addSubview)
        refreshVisualThemeControls()
        reload()
        preview.feed(text: "oshell@server:~$ ls -lah\r\n\u{1b}[32mSUCCESS\u{1b}[0m 已连接 · Unicode 中文 / UTF-8\r\n\u{1b}[33mWARNING\u{1b}[0m 配色预览，不会执行命令\r\n\u{1b}[31mERROR\u{1b}[0m connection refused\r\n")
        for (style, foreground, background) in [("标准", 30, 40), ("明亮", 90, 100)] {
            let samples = ansiExamples.enumerated().map { column, purpose in
                let sgr = column == 0 ? "\(background);\(foreground + 7)" : String(foreground + column)
                return "\u{1b}[\(sgr)m\(purpose)\u{1b}[0m"
            }
            preview.feed(text: style + "  " + samples.joined(separator: "  ") + "\r\n")
        }
        preview.feed(text: "\u{1b}[1mBold\u{1b}[0m  \u{1b}[4mUnderline\u{1b}[0m  \u{1b}[7mReversed\u{1b}[0m  选中文本可预览选区\r\noshell@server:~$ ")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func addWell(_ index: Int, title: String, frame: NSRect) {
        let well = PopupColorWell(frame: frame); well.tag = index; well.target = self; well.action = #selector(colorChanged(_:)); well.setAccessibilityLabel(title)
        addSubview(well); wells.append(well)
    }
    private func stashName() { if let index = custom.firstIndex(where: { $0.id == selectedID }) { custom[index].name = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) } }
    private func reload() {
        loading = true; defer { loading = false }
        schemes.removeAllItems(); schemes.addItems(withTitles: allSchemes.map { scheme in (custom.contains(where: { $0.id == scheme.id }) ? "自定义 · " : "") + scheme.name })
        schemes.selectItem(at: allSchemes.firstIndex { $0.id == selectedID } ?? 0)
        let value = selected, editable = custom.contains { $0.id == selectedID }
        name.stringValue = value.name; name.isEditable = editable; name.isSelectable = editable; deleteButton.isEnabled = editable
        let colors = [value.background, value.foreground, value.cursor, value.cursorText, value.selection, value.selectionText] + value.ansi
        for (well, color) in zip(wells, colors) {
            well.color = NSColor(hex: color)!
            let slot = well.tag >= 6 ? " · ANSI \(well.tag - 6)" : ""
            well.toolTip = (well.accessibilityLabel() ?? "") + slot + " · " + color
        }
        value.apply(to: preview)
        note.stringValue = value.background.lowercased() == value.foreground.lowercased() ? "文字与背景颜色相同，请调整以便阅读。" : "修改预设颜色会自动创建自定义副本；应用后更新全部终端，取消则不保存。"
    }
    private func refreshVisualThemeControls() {
        let picked = selectedVisualTheme
        visualThemeCards.selectedTheme = picked
        themeIconPreview.image = WorkspaceThemeIcon.image(for: picked, localTerminal: false, size: 64)
        applyThemePaletteButton.isEnabled = picked.recommendedTerminalScheme != nil
        visualThemeSummary.stringValue = picked.summary + "（本机外观偏好，不修改共享协议）"
    }

    @objc func visualThemeChanged() {
        refreshVisualThemeControls()
        if selectedVisualTheme != .classic {
            applyRecommendedPalette()
        }
    }

    @objc func applyRecommendedPalette() {
        let picked = selectedVisualTheme
        guard let recommended = picked.recommendedTerminalScheme else { return }
        stashName()
        if let index = custom.firstIndex(where: { $0.id == recommended.id }) {
            custom[index] = recommended
        } else {
            guard custom.count < 64 else { Dialogs.message("自定义配色最多 64 个。"); return }
            custom.append(recommended)
        }
        selectedID = recommended.id
        if let themeIndex = InterfaceTheme.allCases.firstIndex(of: picked.recommendedInterfaceTheme) {
            theme.selectItem(at: themeIndex)
            onThemeChanged?()
        }
        reload()
    }

    @objc func themeChanged() {
        // The settings window owns the preview. A view-only override changes
        // label colors without changing the enclosing tab/window background.
        onThemeChanged?()
    }
    @objc func schemeChanged() {
        stashName(); let index = schemes.indexOfSelectedItem
        guard allSchemes.indices.contains(index) else { return }; selectedID = allSchemes[index].id; reload()
    }
    @objc func copyScheme() {
        stashName(); guard custom.count < 64 else { Dialogs.message("自定义配色最多 64 个。"); return }
        let copy = selected.editableCopy(); custom.append(copy); selectedID = copy.id; reload()
    }
    @objc func deleteScheme() {
        guard custom.contains(where: { $0.id == selectedID }) else { return }
        custom.removeAll { $0.id == selectedID }; selectedID = TerminalColorScheme.presets[0].id; reload()
    }
    @objc func colorChanged(_ sender: NSColorWell) {
        guard !loading else { return }
        let color = sender.color.rgbHex, index = sender.tag
        stashName()
        if !custom.contains(where: { $0.id == selectedID }) { copyScheme() }
        guard let position = custom.firstIndex(where: { $0.id == selectedID }) else { reload(); return }
        switch index {
        case 0: custom[position].background = color
        case 1: custom[position].foreground = color
        case 2: custom[position].cursor = color
        case 3: custom[position].cursorText = color
        case 4: custom[position].selection = color
        case 5: custom[position].selectionText = color
        default: if (6..<22).contains(index) { custom[position].ansi[index - 6] = color }
        }
        reload()
    }
    func values(updating preferences: Preferences) throws -> Preferences {
        stashName(); guard custom.count <= 64 else { throw ModelError.invalid("自定义配色最多 64 个。"); }
        for scheme in custom { try scheme.validate() }
        var result = preferences; result.interfaceTheme = InterfaceTheme.allCases[theme.indexOfSelectedItem]
        result.colorSchemeID = selectedID; result.customColorSchemes = custom; return result
    }
    func dispose() {
        let ownsPanel = wells.contains { $0.isActive }
        for well in wells where well.isActive { well.deactivate() }
        if ownsPanel { NSColorPanel.shared.orderOut(nil) }
        preview.clearSearch()
    }
    @objc private func importScheme() {
        let panel = NSOpenPanel(); panel.title = "导入终端配色"; panel.allowedFileTypes = ["json", "xcs"]
        guard panel.runPopupModal() == .OK, let url = panel.url else { return }
        do {
            let handle = try FileHandle(forReadingFrom: url); defer { handle.closeFile() }
            let imported = try TerminalColorScheme.decodeImport(handle.readData(ofLength: 65537))
            guard custom.count + imported.count <= 64 else { throw ModelError.invalid("导入后超过 64 个自定义配色。"); }
            stashName(); custom += imported; selectedID = imported[0].id; reload()
        } catch { Dialogs.message(error.localizedDescription) }
    }
    @objc private func exportScheme() {
        do {
            stashName(); try selected.validate()
            let panel = NSSavePanel(); panel.title = "导出终端配色"; panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "OShell-colors.json"
            guard panel.runPopupModal() == .OK, let url = panel.url else { return }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try PrivateFile.write(encoder.encode(selected), to: url)
        } catch { Dialogs.message(error.localizedDescription) }
    }
}
