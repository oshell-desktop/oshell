// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

enum SidebarDirectoryVisualStyle: Equatable {
    case classic
    case treeGuides       // 01 Carbon Signal: open/closed folder + 1px tree guide + count pill
    case sectionContainer // 02 Titanium Pulse: subtle container fill on top-level folders + wider guides
    case warmAmberTree    // 03 Obsidian Amber: warm amber dual-state folder + breathing top gap + guides
    case swissAccentRule  // 04 Alabaster Ink: carbon bold + 2px left accent rule on expanded root + guides
    case opsGroupBox      // 05 Nordic Slate: framed group feel + active-connection accent count badge
}

enum ToolbarPresentationStyle: Equatable {
    case classic
    case minimalFlat
    case segmentedPills
    case unifiedBand
    case swissHairline
    case compactOps
}

enum LinkBarPresentationStyle: Equatable {
    case classic
    case ultraThinFlat
    case softPills
    case unifiedBand
    case paperStep
    case compactOps
}

enum TabStripPresentationStyle: Equatable {
    case classic
    case mergedMinimal
    case floatingCard
    case seamlessUnderline
    case swissUnderline
    case compactOps
}

/// Local-only macOS workspace visual theme (layout styling, sidebar directory hierarchy,
/// accent chrome, paired terminal scheme template, and runtime brand icon).
/// Stored strictly in local UserDefaults so the shared v2 configuration contract stays unchanged.
enum WorkspaceVisualTheme: String, CaseIterable, Codable {
    case classic = "classic"
    case carbonSignal = "carbon-signal"
    case titaniumPulse = "titanium-pulse"
    case obsidianAmber = "obsidian-amber"
    case alabasterInk = "alabaster-ink"
    case nordicSlate = "nordic-slate"

    var title: String {
        switch self {
        case .classic: return "经典默认 · OShell"
        case .carbonSignal: return "01 碳灰 · 信号绿（精密树线）"
        case .titaniumPulse: return "02 钛银 · 钴蓝（分段胶囊与悬浮画布）"
        case .obsidianAmber: return "03 曜石 · 熔琥珀（一体色带精修）"
        case .alabasterInk: return "04 雪花石 · 墨印（瑞士三阶浅色）"
        case .nordicSlate: return "05 北欧岩板 · 冰青（运维多窗舱）"
        }
    }

    var shortName: String {
        switch self {
        case .classic: return "经典默认"
        case .carbonSignal: return "碳灰 · 信号绿"
        case .titaniumPulse: return "钛银 · 钴蓝"
        case .obsidianAmber: return "曜石 · 熔琥珀"
        case .alabasterInk: return "雪花石 · 墨印"
        case .nordicSlate: return "北欧岩板 · 冰青"
        }
    }

    var summary: String {
        switch self {
        case .classic: return "保持 OShell 原生系统外观与默认橙色焦点条，仅启用增强的侧栏目录辨识。"
        case .carbonSignal: return "哑光碳灰无框顶栏 + 26pt 超薄书签条 + 精密 1px 目录导轨与信号绿焦点。"
        case .titaniumPulse: return "工具栏 4 组软胶囊聚类 + 悬浮圆角画布卡片 + 分组容器目录与精密钴蓝。"
        case .obsidianAmber: return "工具栏与快捷链接栏一体曜石色带 + 暖琥珀开合目录树，平滑升级零学习成本。"
        case .alabasterInk: return "三阶暖白/米灰/纸白明度阶梯 + 朱砂红下划线标签 + 瑞士左侧 2px 目录标线。"
        case .nordicSlate: return "高密度双顶栏 + 冰青色在线感知目录徽标，适合多机分屏运维。"
        }
    }

    var recommendedInterfaceTheme: InterfaceTheme {
        switch self {
        case .classic: return .system
        case .alabasterInk: return .light
        case .carbonSignal, .titaniumPulse, .obsidianAmber, .nordicSlate: return .dark
        }
    }

    var sidebarDirectoryStyle: SidebarDirectoryVisualStyle {
        switch self {
        case .classic: return .classic
        case .carbonSignal: return .treeGuides
        case .titaniumPulse: return .sectionContainer
        case .obsidianAmber: return .warmAmberTree
        case .alabasterInk: return .swissAccentRule
        case .nordicSlate: return .opsGroupBox
        }
    }

    var toolbarStyle: ToolbarPresentationStyle {
        switch self {
        case .classic: return .classic
        case .carbonSignal: return .minimalFlat
        case .titaniumPulse: return .segmentedPills
        case .obsidianAmber: return .unifiedBand
        case .alabasterInk: return .swissHairline
        case .nordicSlate: return .compactOps
        }
    }

    var linkBarStyle: LinkBarPresentationStyle {
        switch self {
        case .classic: return .classic
        case .carbonSignal: return .ultraThinFlat
        case .titaniumPulse: return .softPills
        case .obsidianAmber: return .unifiedBand
        case .alabasterInk: return .paperStep
        case .nordicSlate: return .compactOps
        }
    }

    var tabStripStyle: TabStripPresentationStyle {
        switch self {
        case .classic: return .classic
        case .carbonSignal: return .mergedMinimal
        case .titaniumPulse: return .floatingCard
        case .obsidianAmber: return .seamlessUnderline
        case .alabasterInk: return .swissUnderline
        case .nordicSlate: return .compactOps
        }
    }

    var toolbarHeight: CGFloat {
        40
    }

    var linkBarHeight: CGFloat {
        switch self {
        case .classic: return 30
        case .titaniumPulse: return 28
        case .carbonSignal, .obsidianAmber, .alabasterInk, .nordicSlate: return 26
        }
    }

    var quickSendHeight: CGFloat {
        switch self {
        case .classic: return 36
        case .titaniumPulse: return 34
        case .carbonSignal, .obsidianAmber, .alabasterInk, .nordicSlate: return 32
        }
    }

    var usesInsetWorkspaceCards: Bool { self == .titaniumPulse }

    var accentColor: NSColor {
        switch self {
        case .classic: return Self.hex(0xFF8550)
        case .carbonSignal: return Self.hex(0x34D399)
        case .titaniumPulse: return Self.hex(0x4F8CFF)
        case .obsidianAmber: return Self.hex(0xF59E56)
        case .alabasterInk: return Self.hex(0xE5484D)
        case .nordicSlate: return Self.hex(0x56D4DD)
        }
    }

    /// High-contrast foreground ink drawn on top of a solid accent button fill.
    func accentForegroundColor(dark: Bool) -> NSColor {
        switch self {
        case .carbonSignal: return dark ? Self.hex(0x091510) : .white
        case .obsidianAmber: return dark ? Self.hex(0x1A1109) : .white
        case .nordicSlate: return dark ? Self.hex(0x08191D) : .white
        case .classic, .titaniumPulse, .alabasterInk: return .white
        }
    }

    /// Accent color adjusted for >= 4.5:1 text/icon/caret contrast against the current surface polarity.
    func readableAccentColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .controlAccentColor
        case .carbonSignal: return dark ? Self.hex(0x34D399) : Self.hex(0x0D8A5E)
        case .titaniumPulse: return dark ? Self.hex(0x4F8CFF) : Self.hex(0x2563EB)
        case .obsidianAmber: return dark ? Self.hex(0xF59E56) : Self.hex(0xC26A1B)
        case .alabasterInk: return dark ? Self.hex(0xF25A5F) : Self.hex(0xD9383E)
        case .nordicSlate: return dark ? Self.hex(0x56D4DD) : Self.hex(0x0E828C)
        }
    }

    /// Button fill for solid primary actions (ensures readable foreground in both dark and light modes).
    func primaryActionFill(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .controlAccentColor
        case .carbonSignal: return dark ? Self.hex(0x34D399) : Self.hex(0x109E6C)
        case .titaniumPulse: return dark ? Self.hex(0x4F8CFF) : Self.hex(0x2563EB)
        case .obsidianAmber: return dark ? Self.hex(0xF59E56) : Self.hex(0xD97724)
        case .alabasterInk: return Self.hex(0xE5484D)
        case .nordicSlate: return dark ? Self.hex(0x56D4DD) : Self.hex(0x0F8A94)
        }
    }

    func toolbarSurface(dark: Bool) -> NSColor? {
        switch self {
        case .classic: return nil
        case .carbonSignal: return dark ? Self.hex(0x14181E) : Self.hex(0xF1F4F6)
        case .titaniumPulse: return dark ? Self.hex(0x161B24) : Self.hex(0xEEF2F7)
        case .obsidianAmber: return dark ? Self.hex(0x1B1D22) : Self.hex(0xF5F2EE)
        case .alabasterInk: return dark ? Self.hex(0x1C1E22) : Self.hex(0xF5F5F1)
        case .nordicSlate: return dark ? Self.hex(0x1B222C) : Self.hex(0xEDF2F6)
        }
    }

    func linkBarSurface(dark: Bool) -> NSColor? {
        switch self {
        case .classic: return nil
        case .carbonSignal: return dark ? Self.hex(0x11151A) : Self.hex(0xEAEFF2)
        case .titaniumPulse: return dark ? Self.hex(0x131821) : Self.hex(0xE8EEF5)
        case .obsidianAmber: return dark ? Self.hex(0x1B1D22) : Self.hex(0xF5F2EE)
        case .alabasterInk: return dark ? Self.hex(0x17191D) : Self.hex(0xECECE6)
        case .nordicSlate: return dark ? Self.hex(0x171D26) : Self.hex(0xE6EDF3)
        }
    }

    func sidebarSurface(dark: Bool) -> NSColor? {
        switch self {
        case .classic: return nil
        case .carbonSignal: return dark ? Self.hex(0x12161C) : Self.hex(0xEEF2F4)
        case .titaniumPulse: return dark ? Self.hex(0x151B25) : Self.hex(0xEDF1F7)
        case .obsidianAmber: return dark ? Self.hex(0x17191E) : Self.hex(0xF2EFEA)
        case .alabasterInk: return dark ? Self.hex(0x191B1F) : Self.hex(0xF1F1EC)
        case .nordicSlate: return dark ? Self.hex(0x181F28) : Self.hex(0xEAEFF5)
        }
    }

    /// Popup / dialog / utility window root surface (`#12161C` matte carbon in Carbon Signal).
    func popupWindowSurface(dark: Bool) -> NSColor? {
        switch self {
        case .classic: return nil
        case .carbonSignal: return dark ? Self.hex(0x12161C) : Self.hex(0xF3F6F8)
        case .titaniumPulse: return dark ? Self.hex(0x141922) : Self.hex(0xEFF3F8)
        case .obsidianAmber: return dark ? Self.hex(0x17191E) : Self.hex(0xF4F1EC)
        case .alabasterInk: return dark ? Self.hex(0x181A1E) : Self.hex(0xF5F5F1)
        case .nordicSlate: return dark ? Self.hex(0x171E27) : Self.hex(0xECF1F6)
        }
    }

    /// Elevated card surface (`AppCard`, `PopupAlert` form card, `TabSessionInfoPanel`, `SyncStatusView`).
    func cardSurface(dark: Bool) -> NSColor? {
        switch self {
        case .classic: return nil
        case .carbonSignal: return dark ? Self.hex(0x161B22) : Self.hex(0xFFFFFF)
        case .titaniumPulse: return dark ? Self.hex(0x1A212E) : Self.hex(0xFFFFFF)
        case .obsidianAmber: return dark ? Self.hex(0x1D2026) : Self.hex(0xFFFFFF)
        case .alabasterInk: return dark ? Self.hex(0x1E2126) : Self.hex(0xFFFFFF)
        case .nordicSlate: return dark ? Self.hex(0x1D2631) : Self.hex(0xFFFFFF)
        }
    }

    /// Secondary capsule / search-bar / control surface (`barAlt: #1C222B` in Carbon Signal).
    func elevatedControlSurface(dark: Bool) -> NSColor? {
        switch self {
        case .classic: return nil
        case .carbonSignal: return dark ? Self.hex(0x1C222B) : Self.hex(0xE5EBF0)
        case .titaniumPulse: return dark ? Self.hex(0x1F2634) : Self.hex(0xFFFFFF)
        case .obsidianAmber: return dark ? Self.hex(0x24272F) : Self.hex(0xFFFFFF)
        case .alabasterInk: return dark ? Self.hex(0x252830) : Self.hex(0xFFFFFF)
        case .nordicSlate: return dark ? Self.hex(0x242E3B) : Self.hex(0xFFFFFF)
        }
    }

    /// Recessed canvas / input / table / code well (`#0E1114` in Carbon Signal).
    func insetWellSurface(dark: Bool) -> NSColor? {
        switch self {
        case .classic: return nil
        case .carbonSignal: return dark ? Self.hex(0x0E1114) : Self.hex(0xFFFFFF)
        case .titaniumPulse: return dark ? Self.hex(0x11151D) : Self.hex(0xFFFFFF)
        case .obsidianAmber: return dark ? Self.hex(0x14161A) : Self.hex(0xFFFFFF)
        case .alabasterInk: return dark ? Self.hex(0x131519) : Self.hex(0xFFFFFF)
        case .nordicSlate: return dark ? Self.hex(0x161B22) : Self.hex(0xFFFFFF)
        }
    }

    func primaryTextColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .labelColor
        case .carbonSignal: return dark ? Self.hex(0xDCE3EC) : Self.hex(0x18202A)
        case .titaniumPulse: return dark ? Self.hex(0xDFE6F2) : Self.hex(0x18202C)
        case .obsidianAmber: return dark ? Self.hex(0xE7E9EE) : Self.hex(0x1F1D1A)
        case .alabasterInk: return dark ? Self.hex(0xE5E7EB) : Self.hex(0x1B1E23)
        case .nordicSlate: return dark ? Self.hex(0xD9E2EC) : Self.hex(0x18222D)
        }
    }

    func secondaryTextColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .secondaryLabelColor
        case .carbonSignal: return dark ? Self.hex(0x7F8B9C) : Self.hex(0x5A6677)
        case .titaniumPulse: return dark ? Self.hex(0x8493A8) : Self.hex(0x5B697E)
        case .obsidianAmber: return dark ? Self.hex(0x8A919E) : Self.hex(0x68635C)
        case .alabasterInk: return dark ? Self.hex(0x8D94A0) : Self.hex(0x69707C)
        case .nordicSlate: return dark ? Self.hex(0x8092A8) : Self.hex(0x586A7E)
        }
    }

    func statusConnectedColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .systemGreen
        case .carbonSignal: return dark ? Self.hex(0x34D399) : Self.hex(0x109E6C)
        case .titaniumPulse: return dark ? Self.hex(0x5AD19A) : Self.hex(0x189660)
        case .obsidianAmber: return dark ? Self.hex(0x84C98B) : Self.hex(0x288A3B)
        case .alabasterInk: return dark ? Self.hex(0x34D399) : Self.hex(0x1F8852)
        case .nordicSlate: return dark ? Self.hex(0x56D4DD) : Self.hex(0x0E828C)
        }
    }

    func statusWarningColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .systemOrange
        case .carbonSignal: return dark ? Self.hex(0xE5B95C) : Self.hex(0xB87A08)
        default: return dark ? Self.hex(0xE8BD68) : Self.hex(0xB87414)
        }
    }

    func statusErrorColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .systemRed
        case .carbonSignal: return dark ? Self.hex(0xF06A6A) : Self.hex(0xC9383D)
        default: return dark ? Self.hex(0xF26D78) : Self.hex(0xC9383D)
        }
    }

    func linksDirectoryColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return dark ? NSColor(srgbRed: 0.36, green: 0.87, blue: 0.78, alpha: 1) : NSColor(srgbRed: 0.05, green: 0.50, blue: 0.45, alpha: 1)
        case .carbonSignal: return dark ? Self.hex(0x34D399) : Self.hex(0x0D8A5E)
        case .titaniumPulse: return dark ? Self.hex(0x4AD4BE) : Self.hex(0x0E8A7A)
        case .obsidianAmber: return dark ? Self.hex(0x45C4B0) : Self.hex(0x0E8573)
        case .alabasterInk: return dark ? Self.hex(0x4AD4BE) : Self.hex(0x0F7F8C)
        case .nordicSlate: return dark ? Self.hex(0x3CD6A8) : Self.hex(0x0D8A68)
        }
    }

    var dynamicToolbarSurface: NSColor {
        guard self != .classic else { return .windowBackgroundColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.toolbarSurface(dark: dark) ?? .windowBackgroundColor
        }
    }

    var dynamicLinkBarSurface: NSColor {
        guard self != .classic else { return .windowBackgroundColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.linkBarSurface(dark: dark) ?? .windowBackgroundColor
        }
    }

    var dynamicSidebarSurface: NSColor {
        guard self != .classic else { return .windowBackgroundColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.sidebarSurface(dark: dark) ?? .windowBackgroundColor
        }
    }

    var dynamicPopupSurface: NSColor {
        guard self != .classic else { return .windowBackgroundColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.popupWindowSurface(dark: dark) ?? .windowBackgroundColor
        }
    }

    var dynamicCardSurface: NSColor {
        guard self != .classic else { return .controlBackgroundColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.cardSurface(dark: dark) ?? .controlBackgroundColor
        }
    }

    var dynamicElevatedControlSurface: NSColor {
        guard self != .classic else { return .controlBackgroundColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.elevatedControlSurface(dark: dark) ?? .controlBackgroundColor
        }
    }

    var dynamicInsetWellSurface: NSColor {
        guard self != .classic else { return .textBackgroundColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.insetWellSurface(dark: dark) ?? .textBackgroundColor
        }
    }

    var dynamicReadableAccent: NSColor {
        guard self != .classic else { return .controlAccentColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.readableAccentColor(dark: dark)
        }
    }

    var dynamicDividerColor: NSColor {
        guard self != .classic else { return .separatorColor }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return self.dividerColor(dark: dark)
        }
    }

    func workspaceFrameSurface(dark: Bool) -> NSColor? {
        guard usesInsetWorkspaceCards else { return nil }
        return dark ? Self.hex(0x0B0F16) : Self.hex(0xDCE4EF)
    }

    func sidebarGuideColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return NSColor.labelColor.withAlphaComponent(dark ? 0.14 : 0.14)
        case .carbonSignal: return NSColor.white.withAlphaComponent(dark ? 0.13 : 0).blended(withFraction: dark ? 0 : 1, of: NSColor.black.withAlphaComponent(0.13)) ?? NSColor.separatorColor
        case .titaniumPulse: return accentColor.withAlphaComponent(dark ? 0.28 : 0.24)
        case .obsidianAmber: return accentColor.withAlphaComponent(dark ? 0.24 : 0.24)
        case .alabasterInk: return (dark ? NSColor.white : Self.hex(0x1B1E23)).withAlphaComponent(dark ? 0.16 : 0.15)
        case .nordicSlate: return accentColor.withAlphaComponent(dark ? 0.26 : 0.26)
        }
    }

    func directoryFolderColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return dark ? NSColor(srgbRed: 0.93, green: 0.75, blue: 0.36, alpha: 1) : NSColor(srgbRed: 0.72, green: 0.49, blue: 0.09, alpha: 1)
        case .carbonSignal: return dark ? Self.hex(0xE5B95C) : Self.hex(0xB88214)
        case .titaniumPulse: return dark ? Self.hex(0x6EA3FF) : Self.hex(0x2D6CE0)
        case .obsidianAmber: return dark ? Self.hex(0xD8AD6F) : Self.hex(0x9A6824)
        case .alabasterInk: return dark ? Self.hex(0xD8A24A) : Self.hex(0xB87314)
        case .nordicSlate: return dark ? Self.hex(0xD9B66C) : Self.hex(0x9C751C)
        }
    }

    func dividerColor(dark: Bool) -> NSColor {
        switch self {
        case .classic: return .separatorColor
        case .titaniumPulse: return (dark ? Self.hex(0x9AB8F5) : Self.hex(0x1E3A6E)).withAlphaComponent(dark ? 0.14 : 0.13)
        case .obsidianAmber: return (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.07 : 0.085)
        case .alabasterInk: return (dark ? NSColor.white : Self.hex(0x1B1E23)).withAlphaComponent(dark ? 0.09 : 0.115)
        case .nordicSlate: return (dark ? Self.hex(0x98C6D9) : Self.hex(0x1A3447)).withAlphaComponent(dark ? 0.13 : 0.12)
        default: return (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.09 : 0.09)
        }
    }

    /// Standard custom TerminalColorScheme template (compatible with OShellCore & oshell-desktop v2).
    var recommendedTerminalScheme: TerminalColorScheme? {
        switch self {
        case .classic:
            return nil
        case .carbonSignal:
            var s = TerminalColorScheme(
                id: "custom-theme-carbon-signal",
                name: "碳灰 · 信号绿",
                background: "#0E1114",
                foreground: "#E4E8EC",
                cursor: "#34D399",
                selection: "#1D3A34",
                selectionText: "#E6FFF6",
                ansi: [
                    "#1E242B", "#F06A6A", "#34D399", "#E5B95C", "#5C9DF5", "#B98EFF", "#45C7D4", "#CDD5DF",
                    "#5F6B7A", "#FF8A8A", "#5CE8B4", "#F3CE7A", "#82B5FF", "#CFAEFF", "#6EDAE4", "#F2F5F8"
                ]
            )
            s.cursorText = "#091510"
            return s
        case .titaniumPulse:
            var s = TerminalColorScheme(
                id: "custom-theme-titanium-pulse",
                name: "钛银 · 钴蓝",
                background: "#11151D",
                foreground: "#E3E8F2",
                cursor: "#4F8CFF",
                selection: "#223659",
                selectionText: "#F0F6FF",
                ansi: [
                    "#1F2633", "#F26D78", "#5AD19A", "#E8BD68", "#4F8CFF", "#B28DF5", "#4DC9D6", "#CED7E6",
                    "#637087", "#FF8E97", "#7CE3B2", "#F5D28A", "#79A8FF", "#CAAEFF", "#76DCE6", "#F4F7FC"
                ]
            )
            s.cursorText = "#0A1220"
            return s
        case .obsidianAmber:
            var s = TerminalColorScheme(
                id: "custom-theme-obsidian-amber",
                name: "曜石 · 熔琥珀",
                background: "#14161A",
                foreground: "#EAECEF",
                cursor: "#F59E56",
                selection: "#423124",
                selectionText: "#FFF4E8",
                ansi: [
                    "#242830", "#EF6B63", "#84C98B", "#F0BE66", "#72A6F2", "#C59AE8", "#6BC8CC", "#D3D7DF",
                    "#6B7380", "#FF8F88", "#A2DBA8", "#FAD289", "#97BFFF", "#D8B9F2", "#92DCDF", "#F7F8FA"
                ]
            )
            s.cursorText = "#1A1109"
            return s
        case .alabasterInk:
            var s = TerminalColorScheme(
                id: "custom-theme-alabaster-ink",
                name: "雪花石 · 墨印",
                background: "#F9F9F7",
                foreground: "#1B1E23",
                cursor: "#E5484D",
                selection: "#DCE6F2",
                selectionText: "#111827",
                ansi: [
                    "#1B1E23", "#C9383D", "#1F8852", "#A66D00", "#2563EB", "#8A43C4", "#0F7F8C", "#6B7280",
                    "#525866", "#E5484D", "#29A366", "#C2820A", "#3B82F6", "#A15CE0", "#169AA8", "#9CA3AF"
                ]
            )
            s.cursorText = "#FFFFFF"
            return s
        case .nordicSlate:
            var s = TerminalColorScheme(
                id: "custom-theme-nordic-slate",
                name: "北欧岩板 · 冰青",
                background: "#161B22",
                foreground: "#D8E0EA",
                cursor: "#56D4DD",
                selection: "#213D47",
                selectionText: "#EBFCFF",
                ansi: [
                    "#252E3A", "#E5737B", "#7BC99B", "#E3BF76", "#72A7E6", "#B797DE", "#56D4DD", "#C7D2DF",
                    "#647387", "#F2949B", "#9ADBB4", "#F0D395", "#95BFF0", "#CEB5ED", "#84E4EB", "#EEF3F8"
                ]
            )
            s.cursorText = "#0A181B"
            return s
        }
    }

    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 255) / 255,
            green: CGFloat((value >> 8) & 255) / 255,
            blue: CGFloat(value & 255) / 255,
            alpha: alpha
        )
    }
}

enum WorkspaceVisualThemePreferences {
    static let themeKey = "OShell.visualTheme.id"
    static let syncDockIconKey = "OShell.visualTheme.syncDockIcon"
    static let didChange = Notification.Name("app.oshell.visualThemeChanged")
    static let dockTileDidChange = Notification.Name("app.oshell.visualThemeDockTileChanged")

    static var hostPreferenceDomain: String {
        if let host = Bundle.main.object(forInfoDictionaryKey: "OShellHostBundleIdentifier") as? String, !host.isEmpty {
            return host
        }
        return Bundle.main.bundleIdentifier ?? "app.oshell.mac"
    }

    private static var usesExternalHostDomain: Bool {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "OShellHostBundleIdentifier") as? String, !host.isEmpty else {
            return false
        }
        return host != Bundle.main.bundleIdentifier
    }

    static var current: WorkspaceVisualTheme {
        if usesExternalHostDomain {
            let domain = hostPreferenceDomain as CFString
            CFPreferencesAppSynchronize(domain)
            if let raw = CFPreferencesCopyAppValue(themeKey as CFString, domain) as? String,
               let parsed = WorkspaceVisualTheme(rawValue: raw) {
                return parsed
            }
            return .classic
        }
        guard let raw = UserDefaults.standard.string(forKey: themeKey),
              let parsed = WorkspaceVisualTheme(rawValue: raw) else {
            return .classic
        }
        return parsed
    }

    static var syncDockIcon: Bool {
        if usesExternalHostDomain {
            let domain = hostPreferenceDomain as CFString
            CFPreferencesAppSynchronize(domain)
            var exists = DarwinBoolean(false)
            let val = CFPreferencesGetAppBooleanValue(syncDockIconKey as CFString, domain, &exists)
            return exists.boolValue ? val : true
        }
        if UserDefaults.standard.object(forKey: syncDockIconKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: syncDockIconKey)
    }

    static func synchronizeDockTileState() {
        CFPreferencesAppSynchronize(hostPreferenceDomain as CFString)
        DistributedNotificationCenter.default().postNotificationName(
            dockTileDidChange,
            object: hostPreferenceDomain,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    static func apply(theme: WorkspaceVisualTheme, syncDockIcon: Bool) {
        let changed = current != theme || self.syncDockIcon != syncDockIcon
        UserDefaults.standard.set(theme.rawValue, forKey: themeKey)
        UserDefaults.standard.set(syncDockIcon, forKey: syncDockIconKey)
        synchronizeDockTileState()
        applyApplicationIcon()
        if changed {
            NotificationCenter.default.post(name: didChange, object: theme)
        }
    }

    static func applyApplicationIcon(localTerminal: Bool = OShellAppPair.ownsLocalWindows) {
        let theme = current
        if syncDockIcon, theme != .classic {
            let themedResource = (localTerminal ? "LocalTerminal-" : "OShell-") + theme.rawValue
            if let url = Bundle.main.url(forResource: themedResource, withExtension: "icns"),
               let bundledThemeIcon = NSImage(contentsOf: url) {
                NSApp.applicationIconImage = bundledThemeIcon
            } else {
                NSApp.applicationIconImage = WorkspaceThemeIcon.image(for: theme, localTerminal: localTerminal, size: 512)
            }
            return
        }
        let resource = localTerminal ? "LocalTerminal" : "OShell"
        let legacyResource = localTerminal ? "oTerm" : "OShell"
        if let url = Bundle.main.url(forResource: resource, withExtension: "icns")
            ?? Bundle.main.url(forResource: legacyResource, withExtension: "icns"),
           let bundled = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = bundled
        } else {
            NSApp.applicationIconImage = WorkspaceThemeIcon.image(for: .classic, localTerminal: localTerminal, size: 512)
        }
    }
}

/// Pure CoreGraphics icon renderer for all 5 minimalist themes (OShell + oTerm) plus Classic fallback.
enum WorkspaceThemeIcon {
    private struct CacheKey: Hashable {
        let theme: WorkspaceVisualTheme
        let localTerminal: Bool
        let pixels: Int
    }
    private static var cache = [CacheKey: NSImage]()

    static func image(for theme: WorkspaceVisualTheme, localTerminal: Bool = false, size: CGFloat = 128) -> NSImage {
        let pixels = max(16, Int(round(size)))
        let key = CacheKey(theme: theme, localTerminal: localTerminal, pixels: pixels)
        if let cached = cache[key] { return cached }
        let backingPixels = min(1024, max(32, pixels * 2))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(
                  data: nil,
                  width: backingPixels,
                  height: backingPixels,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return NSImage(size: NSSize(width: size, height: size))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        cg.scaleBy(x: CGFloat(backingPixels) / 1024, y: CGFloat(backingPixels) / 1024)
        draw(theme: theme, localTerminal: localTerminal)
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = cg.makeImage() else {
            return NSImage(size: NSSize(width: size, height: size))
        }
        let rendered = NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
        cache[key] = rendered
        return rendered
    }

    private static func c(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        WorkspaceVisualTheme.hex(value, alpha: alpha)
    }

    private static func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }

    private static func strokeRounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, width: CGFloat, tint: NSColor) {
        let path = rounded(x + width / 2, y + width / 2, w - width, h - width, r)
        path.lineWidth = width
        tint.setStroke()
        path.stroke()
    }

    private static func strokeLine(_ points: [NSPoint], width: CGFloat, tint: NSColor) {
        let path = NSBezierPath()
        path.move(to: points[0])
        points.dropFirst().forEach { path.line(to: $0) }
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        tint.setStroke()
        path.stroke()
    }

    private static func fillLinear(_ path: NSBezierPath, start: NSColor, end: NSColor, diagonal: Bool = false) {
        guard let cg = NSGraphicsContext.current?.cgContext,
              let s = start.usingColorSpace(.sRGB),
              let e = end.usingColorSpace(.sRGB),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space, colors: [s.cgColor, e.cgColor] as CFArray, locations: [0, 1]) else {
            start.setFill()
            path.fill()
            return
        }
        let b = path.bounds
        cg.saveGState()
        path.addClip()
        let p0 = diagonal ? CGPoint(x: b.minX, y: b.maxY) : CGPoint(x: b.midX, y: b.maxY)
        let p1 = diagonal ? CGPoint(x: b.maxX, y: b.minY) : CGPoint(x: b.midX, y: b.minY)
        cg.drawLinearGradient(gradient, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        cg.restoreGState()
    }

    private static func fillRadialGlow(_ rect: NSRect, centerTint: NSColor, edgeTint: NSColor) {
        guard let cg = NSGraphicsContext.current?.cgContext,
              let s = centerTint.usingColorSpace(.sRGB),
              let e = edgeTint.usingColorSpace(.sRGB),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space, colors: [s.cgColor, e.cgColor] as CFArray, locations: [0, 1]) else { return }
        cg.saveGState()
        NSBezierPath(ovalIn: rect).addClip()
        cg.translateBy(x: rect.midX, y: rect.midY)
        cg.scaleBy(x: rect.width / 2, y: rect.height / 2)
        cg.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [.drawsAfterEndLocation])
        cg.restoreGState()
    }

    static func draw(theme: WorkspaceVisualTheme, localTerminal: Bool) {
        switch (theme, localTerminal) {
        case (.classic, true):
            let bezel = rounded(88, 88, 848, 848, 190)
            fillLinear(bezel, start: c(0x555D60), end: c(0x272B2E))
            let glass = rounded(109, 109, 806, 806, 170)
            fillLinear(glass, start: c(0x252A2D), end: c(0x111416))
            strokeLine([NSPoint(x: 287, y: 664), NSPoint(x: 461, y: 513), NSPoint(x: 287, y: 362)], width: 70, tint: c(0xF1F4EF))
            c(0x8BE3A9).setFill(); rounded(538, 348, 195, 62, 13).fill()

        case (.classic, false):
            let shell = rounded(104, 104, 816, 816, 196)
            fillLinear(shell, start: c(0xFFA764), end: c(0xE8532E))
            strokeRounded(106, 106, 812, 812, 194, width: 6, tint: c(0xFFD2AD, alpha: 0.52))
            c(0x14171D).setFill(); rounded(148, 148, 728, 728, 156).fill()
            let screen = rounded(158, 158, 708, 708, 148)
            fillLinear(screen, start: c(0x262D38), end: c(0x13171E))
            c(0xFF8550).setFill(); rounded(234, 796, 26, 26, 13).fill()
            c(0x525D6E).setFill(); rounded(280, 796, 26, 26, 13).fill(); rounded(326, 796, 26, 26, 13).fill()
            strokeLine([NSPoint(x: 286, y: 590), NSPoint(x: 448, y: 452), NSPoint(x: 286, y: 314)], width: 74, tint: c(0xF8FAFC))
            let cursor = rounded(520, 282, 206, 68, 22)
            fillLinear(cursor, start: c(0xFFA05C), end: c(0xFF6B3D))

        case (.carbonSignal, true):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0x353B42), end: c(0x1E2227))
            strokeRounded(88, 88, 848, 848, 192, width: 8, tint: c(0xFFFFFF, alpha: 0.18))
            c(0x14171B).setFill(); rounded(164, 164, 696, 696, 124).fill()
            strokeRounded(164, 164, 696, 696, 124, width: 4, tint: c(0xFFFFFF, alpha: 0.07))
            strokeLine([NSPoint(x: 312, y: 634), NSPoint(x: 460, y: 512), NSPoint(x: 312, y: 390)], width: 58, tint: c(0xDCE3EA))
            c(0x34D399).setFill(); rounded(522, 382, 188, 36, 18).fill()

        case (.carbonSignal, false):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0x22272E), end: c(0x0C0F13))
            strokeRounded(88, 88, 848, 848, 192, width: 8, tint: c(0xFFFFFF, alpha: 0.18))
            c(0x34D399, alpha: 0.9).setFill(); rounded(206, 798, 96, 16, 8).fill()
            c(0xFFFFFF, alpha: 0.14).setFill(); rounded(322, 798, 40, 16, 8).fill()
            c(0xFFFFFF, alpha: 0.06).setFill(); NSRect(x: 176, y: 736, width: 672, height: 4).fill()
            fillRadialGlow(NSRect(x: 475, y: 262, width: 330, height: 180), centerTint: c(0x34D399, alpha: 0.22), edgeTint: c(0x34D399, alpha: 0))
            strokeLine([NSPoint(x: 276, y: 608), NSPoint(x: 448, y: 476), NSPoint(x: 276, y: 344)], width: 76, tint: c(0xF1F5F9))
            let cursor = rounded(528, 332, 212, 64, 22)
            fillLinear(cursor, start: c(0x5EEAB5), end: c(0x22B883))

        case (.titaniumPulse, true):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0xEEF2F7), end: c(0xCFD8E5))
            strokeRounded(88, 88, 848, 848, 192, width: 8, tint: c(0xFFFFFF, alpha: 0.88))
            strokeLine([NSPoint(x: 294, y: 640), NSPoint(x: 452, y: 512), NSPoint(x: 294, y: 384)], width: 68, tint: c(0x18202C))
            c(0x3B7BF6).setFill(); rounded(528, 378, 194, 54, 18).fill()

        case (.titaniumPulse, false):
            let outer = rounded(88, 88, 848, 848, 192)
            fillLinear(outer, start: c(0x313B4B), end: c(0x12161F), diagonal: true)
            strokeRounded(88, 88, 848, 848, 192, width: 8, tint: c(0xD7E5FF, alpha: 0.24))
            let inner = rounded(148, 148, 728, 728, 136)
            fillLinear(inner, start: c(0x1B212E), end: c(0x0F131B))
            strokeRounded(148, 148, 728, 728, 136, width: 4, tint: c(0xFFFFFF, alpha: 0.07))
            strokeLine([NSPoint(x: 248, y: 628), NSPoint(x: 396, y: 504), NSPoint(x: 248, y: 380)], width: 64, tint: c(0x4F8CFF, alpha: 0.28))
            strokeLine([NSPoint(x: 326, y: 628), NSPoint(x: 474, y: 504), NSPoint(x: 326, y: 380)], width: 72, tint: c(0xF4F7FC))
            let block = rounded(574, 372, 118, 264, 34)
            fillLinear(block, start: c(0x76AAFF), end: c(0x3877F2))

        case (.obsidianAmber, true):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0x2A2D33), end: c(0x17191D))
            strokeRounded(88, 88, 848, 848, 192, width: 8, tint: c(0xFFFFFF, alpha: 0.16))
            strokeLine([NSPoint(x: 294, y: 636), NSPoint(x: 452, y: 512), NSPoint(x: 294, y: 388)], width: 66, tint: c(0xE8EAEE))
            c(0xF59E56).setFill(); rounded(530, 380, 186, 52, 18).fill()

        case (.obsidianAmber, false):
            let ring = rounded(88, 88, 848, 848, 192)
            fillLinear(ring, start: c(0xFFBE82), end: c(0xC96428))
            let body = rounded(116, 116, 792, 792, 166)
            fillLinear(body, start: c(0x22252B), end: c(0x121418))
            strokeRounded(116, 116, 792, 792, 166, width: 4, tint: c(0xFFFFFF, alpha: 0.09))
            c(0xF59E56).setFill(); rounded(204, 784, 36, 36, 18).fill()
            c(0xFFFFFF, alpha: 0.13).setFill(); rounded(260, 784, 36, 36, 18).fill()
            fillRadialGlow(NSRect(x: 476, y: 276, width: 300, height: 176), centerTint: c(0xF59E56, alpha: 0.16), edgeTint: c(0xF59E56, alpha: 0))
            strokeLine([NSPoint(x: 278, y: 614), NSPoint(x: 446, y: 480), NSPoint(x: 278, y: 346)], width: 76, tint: c(0xF8FAFC))
            let cursor = rounded(524, 336, 214, 64, 22)
            fillLinear(cursor, start: c(0xFFB778), end: c(0xEC853B))

        case (.alabasterInk, true):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0xEAECE9), end: c(0xDCDFD9))
            strokeRounded(88, 88, 848, 848, 192, width: 6, tint: c(0x1B1E23, alpha: 0.12))
            strokeLine([NSPoint(x: 298, y: 636), NSPoint(x: 452, y: 512), NSPoint(x: 298, y: 388)], width: 56, tint: c(0x1B1E23))
            c(0x1B1E23).setFill(); rounded(528, 380, 184, 40, 14).fill()

        case (.alabasterInk, false):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0xFFFFFF), end: c(0xECECE7))
            strokeRounded(88, 88, 848, 848, 192, width: 6, tint: c(0x1B1E23, alpha: 0.10))
            c(0x1B1E23, alpha: 0.08).setFill(); NSRect(x: 176, y: 754, width: 672, height: 4).fill()
            c(0xE5484D).setFill(); rounded(196, 804, 32, 32, 16).fill()
            c(0x1B1E23, alpha: 0.14).setFill(); rounded(252, 812, 110, 16, 8).fill()
            strokeLine([NSPoint(x: 276, y: 610), NSPoint(x: 448, y: 476), NSPoint(x: 276, y: 342)], width: 78, tint: c(0x171A1F))
            let cursor = rounded(530, 332, 206, 64, 20)
            fillLinear(cursor, start: c(0xF25A5F), end: c(0xD63B40))

        case (.nordicSlate, true):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0x28313D), end: c(0x191F28))
            strokeRounded(88, 88, 848, 848, 192, width: 7, tint: c(0xA6C4D8, alpha: 0.18))
            c(0x56D4DD).setFill(); rounded(210, 346, 24, 332, 12).fill()
            strokeLine([NSPoint(x: 326, y: 628), NSPoint(x: 474, y: 512), NSPoint(x: 326, y: 396)], width: 64, tint: c(0xE3ECF5))
            c(0x56D4DD, alpha: 0.88).setFill(); rounded(544, 384, 176, 48, 16).fill()

        case (.nordicSlate, false):
            let bg = rounded(88, 88, 848, 848, 192)
            fillLinear(bg, start: c(0x252E3B), end: c(0x141921))
            strokeRounded(88, 88, 848, 848, 192, width: 8, tint: c(0xC8E8F0, alpha: 0.24))
            c(0xD8E8F5, alpha: 0.08).setFill(); NSRect(x: 168, y: 746, width: 688, height: 4).fill()
            c(0xD8E8F5, alpha: 0.06).setFill(); NSRect(x: 510, y: 168, width: 4, height: 580).fill()
            c(0x56D4DD).setFill(); rounded(168, 742, 344, 10, 5).fill()
            strokeLine([NSPoint(x: 276, y: 604), NSPoint(x: 444, y: 476), NSPoint(x: 276, y: 348)], width: 74, tint: c(0xE9F1F8))
            let cursor = rounded(546, 338, 198, 62, 20)
            fillLinear(cursor, start: c(0x7CE8F0), end: c(0x3BBCC7))
        }
    }
}
