// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit
import QuartzCore
import SwiftTerm
import OShellCore

/// Verifies live AppKit & Metal rendering across Classic and all 5 minimalist workspace themes
/// under both GPU (Metal) and CPU terminal rendering, with Toolbar, Quick Link Bar, Sidebar, Tab Strip,
/// Terminal canvas, and QuickSend Bar all visible simultaneously.
enum VisualThemesTest {
    private final class Runner {
        let workspace: WorkspaceController
        let outputURL: URL
        let snapshotDir: URL
        var checks = [String: Bool]()
        var diagnostics = [[String: Any]]()

        init(workspace: WorkspaceController, outputPath: String) {
            self.workspace = workspace
            self.outputURL = URL(fileURLWithPath: outputPath)
            if let customDir = ProcessInfo.processInfo.environment["OSHELL_VISUAL_THEMES_SNAPSHOT_DIR"] {
                self.snapshotDir = URL(fileURLWithPath: customDir)
            } else {
                self.snapshotDir = outputURL.deletingLastPathComponent()
            }
            try? FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
        }

        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }

        func start() {
            guard let window = workspace.window else {
                finish()
                return
            }
            var config = workspace.configuration
            config.preferences.masterWarningAcknowledged = true
            config.preferences.quickSendBarVisible = true
            config.preferences.metal = true
            let p1 = SessionProfile(name: "core-gw-01", group: "生产集群/核心网关", kind: .ssh, host: "10.0.1.11", username: "ops")
            let p2 = SessionProfile(name: "k8s-master", group: "生产集群", kind: .ssh, host: "10.0.1.20", username: "root")
            let p3 = SessionProfile(name: "db-replica", group: "基础运维", kind: .ssh, host: "10.0.2.15", username: "dba")
            config.profiles = [p1, p2, p3]
            config.directories = ["生产集群", "生产集群/核心网关", "基础运维"]
            config.sessionLinks.visible = true
            config.sessionLinks.folders = ["生产快捷", "网关巡检"]
            config.sessionLinks.entries = [
                SessionLink(profileID: p1.id, name: "core-gw-01", folder: ""),
                SessionLink(profileID: p2.id, name: "k8s-master", folder: ""),
                SessionLink(profileID: p3.id, name: "db-replica", folder: "生产快捷")
            ]
            _ = workspace.saveConfiguration(config)

            window.setFrame(NSRect(x: 120, y: 120, width: 1180, height: 788), display: true)
            workspace.setSessionSidebarVisible(true, focusSearch: false)
            workspace.sessionSidebar.outline.expandItem(nil, expandChildren: true)

            workspace.newBlankTab()
            workspace.newBlankTab()
            if let firstTab = workspace.tabs.first {
                workspace.select(firstTab, focus: false)
            }
            if let pane = workspace.selectedTab?.activePane {
                pane.terminal.feed(text: "\u{1b}[0m\u{1b}[2J\u{1b}[H\u{1b}[32moshell@mac-mini\u{1b}[0m:\u{1b}[34m~/workSpaces\u{1b}[0m$ ls -la\r\n" +
                    "drwxr-xr-x  12 ops  staff   384 Dec 11 20:55 \u{1b}[36mSources\u{1b}[0m\r\n" +
                    "-rw-r--r--   1 ops  staff  4210 Dec 11 20:55 Package.swift\r\n" +
                    "\u{1b}[33mWARN\u{1b}[0m latency=1.4ms  \u{1b}[31mERR\u{1b}[0m=0  \u{1b}[32mOK\u{1b}[0m\r\n")
            }
            workspace.quickSendBar.field.stringValue = "ls -la"

            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)

            let scenarios: [(name: String, theme: WorkspaceVisualTheme, interfaceTheme: InterfaceTheme, applyRecommendedScheme: Bool, sidebarVisible: Bool, metal: Bool)] = [
                ("repro-alabaster-dark-nosidebar-metal", .alabasterInk, .dark, false, false, true),
                ("repro-alabaster-dark-sidebar-metal", .alabasterInk, .dark, false, true, true),
                ("classic-dark-metal", .classic, .dark, false, true, true),
                ("carbon-signal-metal", .carbonSignal, .dark, true, true, true),
                ("titanium-pulse-metal", .titaniumPulse, .dark, true, true, true),
                ("obsidian-amber-metal", .obsidianAmber, .dark, true, true, true),
                ("alabaster-ink-light-metal", .alabasterInk, .light, true, true, true),
                ("nordic-slate-metal", .nordicSlate, .dark, true, true, true),
                ("titanium-pulse-cpu", .titaniumPulse, .dark, true, true, false),
                ("alabaster-ink-light-cpu", .alabasterInk, .light, true, true, false)
            ]

            func runNext(_ index: Int) {
                guard index < scenarios.count else {
                    self.captureCarbonSignalPopupsAndDetails()
                    WorkspaceVisualThemePreferences.apply(theme: .classic, syncDockIcon: false)
                    finish()
                    return
                }
                let sc = scenarios[index]
                var cfg = workspace.configuration
                cfg.preferences.metal = sc.metal
                cfg.preferences.interfaceTheme = sc.interfaceTheme
                if sc.applyRecommendedScheme, let recommended = sc.theme.recommendedTerminalScheme {
                    if let idx = cfg.preferences.customColorSchemes.firstIndex(where: { $0.id == recommended.id }) {
                        cfg.preferences.customColorSchemes[idx] = recommended
                    } else {
                        cfg.preferences.customColorSchemes.append(recommended)
                    }
                    cfg.preferences.colorSchemeID = recommended.id
                } else {
                    cfg.preferences.colorSchemeID = "oshell-dark"
                }
                _ = workspace.saveConfiguration(cfg)
                ApplicationAppearance.apply(sc.interfaceTheme)
                workspace.setSessionSidebarVisible(sc.sidebarVisible, focusSearch: false)
                if sc.sidebarVisible {
                    workspace.sessionSidebar.outline.expandItem(nil, expandChildren: true)
                }
                WorkspaceVisualThemePreferences.apply(theme: sc.theme, syncDockIcon: true)
                workspace.tabs.flatMap { $0.layout.panes }.forEach {
                    $0.apply(workspace.configuration.preferences)
                    $0.prepareForDisplay()
                }
                workspace.refreshTerminalChrome()
                workspace.sessionSidebar.activeProfileIDs = [p1.id]
                workspace.sessionLinkBar.activeProfileIDs = [p1.id]
                if let pane = workspace.selectedTab?.activePane {
                    workspace.window?.makeFirstResponder(pane.terminal)
                    pane.terminal.feed(text: "\u{1b}[0m\u{1b}[2J\u{1b}[H\u{1b}[32moshell@mac-mini\u{1b}[0m:\u{1b}[34m~/workSpaces\u{1b}[0m$ ls -la\r\n" +
                        "drwxr-xr-x  12 ops  staff   384 Dec 11 20:55 \u{1b}[36mSources\u{1b}[0m\r\n" +
                        "-rw-r--r--   1 ops  staff  4210 Dec 11 20:55 Package.swift\r\n" +
                        "\u{1b}[33mWARN\u{1b}[0m latency=1.4ms  \u{1b}[31mERR\u{1b}[0m=0  \u{1b}[32mOK\u{1b}[0m  theme=\(sc.theme.rawValue)\r\n")
                }
                workspace.window?.contentView?.layoutSubtreeIfNeeded()
                workspace.window?.display()
                CATransaction.flush()

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.inspectAndCapture(scenario: sc.name, theme: sc.theme, sidebarVisible: sc.sidebarVisible, metal: sc.metal)
                    runNext(index + 1)
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                runNext(0)
            }
        }

        func renderComposite(window: NSWindow, root: NSView) -> NSBitmapImageRep? {
            let scale: CGFloat = 2
            let bounds = root.bounds
            guard bounds.width > 0, bounds.height > 0,
                  let context = CGContext(
                      data: nil,
                      width: Int(bounds.width * scale),
                      height: Int(bounds.height * scale),
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            context.scaleBy(x: scale, y: scale)
            root.effectiveAppearance.performAsCurrentDrawingAppearance {
                context.setFillColor(window.backgroundColor.cgColor)
                context.fill(bounds)
                root.layer?.render(in: context)
            }
            for terminal in descendants(root).compactMap({ $0 as? TerminalView }) where !terminal.isHiddenOrHasHiddenAncestor {
                let box = terminal.bounds
                guard box.width > 0, box.height > 0,
                      let textContext = CGContext(
                          data: nil,
                          width: Int(ceil(box.width * scale)),
                          height: Int(ceil(box.height * scale)),
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else { continue }
                textContext.scaleBy(x: scale, y: scale)
                textContext.textMatrix = .identity
                textContext.textPosition = .zero
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: textContext, flipped: terminal.isFlipped)
                terminal.draw(box)
                NSGraphicsContext.restoreGraphicsState()
                if let textImage = textContext.makeImage() {
                    let fullRect = terminal.convert(box, to: root)
                    let clipRect = terminal.convert(terminal.visibleRect, to: root)
                    guard clipRect.width > 0, clipRect.height > 0 else { continue }
                    context.saveGState()
                    context.clip(to: clipRect)
                    context.setFillColor(terminal.nativeBackgroundColor.cgColor)
                    context.fill(fullRect)
                    context.draw(textImage, in: fullRect)
                    context.restoreGState()
                }
            }
            for overlay in descendants(root).compactMap({ $0 as? ZmodemProgressView }) where !overlay.isHiddenOrHasHiddenAncestor {
                let box = overlay.bounds
                guard box.width > 0, box.height > 0,
                      let ovBitmap = overlay.bitmapImageRepForCachingDisplay(in: box) else { continue }
                overlay.cacheDisplay(in: box, to: ovBitmap)
                if let ovImage = ovBitmap.cgImage {
                    let rect = overlay.convert(box, to: root)
                    context.draw(ovImage, in: rect)
                }
            }
            // Draw macOS window traffic lights at their live NSWindow coordinates when fullSizeContentView fuses the titlebar.
            if window.styleMask.contains(.fullSizeContentView), !window.styleMask.contains(.fullScreen) {
                let specs: [(NSWindow.ButtonType, CGFloat, CGFloat, CGFloat)] = [
                    (.closeButton, 1.0, 0.373, 0.341),
                    (.miniaturizeButton, 0.996, 0.737, 0.180),
                    (.zoomButton, 0.157, 0.784, 0.251)
                ]
                for (type, r, g, b) in specs {
                    guard let btn = window.standardWindowButton(type), !btn.isHidden else { continue }
                    let winRect = btn.convert(btn.bounds, to: nil)
                    let rootRect = root.convert(winRect, from: nil)
                    let dotRect = NSRect(x: rootRect.midX - 6, y: rootRect.midY - 6, width: 12, height: 12)
                    context.saveGState()
                    context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
                    context.fillEllipse(in: dotRect)
                    context.restoreGState()
                }
            }
            guard let cgImage = context.makeImage() else { return nil }
            return NSBitmapImageRep(cgImage: cgImage)
        }

        func inspectAndCapture(scenario: String, theme: WorkspaceVisualTheme, sidebarVisible: Bool, metal: Bool) {
            guard let window = workspace.window, let root = window.contentView else { return }
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()

            let toolbarHost = workspace.topToolbar?.enclosingScrollView as? WorkspaceToolbarHost
            let toolbar = workspace.topToolbar
            let linkBar = workspace.sessionLinkBar
            let sidebar = workspace.sessionSidebar
            let tabStrip = descendants(root).compactMap { $0 as? TabStripView }.first { !$0.isHiddenOrHasHiddenAncestor }
            let terminal = workspace.selectedTab?.activePane.terminal
            let quickSend = workspace.quickSendBar

            var entry: [String: Any] = [
                "scenario": scenario,
                "theme": theme.rawValue,
                "metal": metal,
                "metalPresentedFrames": terminal?.metalRendererStatus.presentedFrameCount ?? 0
            ]

            // 1. Raw AppKit cacheDisplay (catches any unclipped dirtyRect.fill() bleed across sibling views!)
            if let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                root.cacheDisplay(in: root.bounds, to: bitmap)
                let appkitBands = bandVariance(in: bitmap, root: root, toolbarHost: toolbarHost, linkBar: linkBar, sidebar: sidebarVisible ? sidebar : nil, tabStrip: tabStrip, terminal: nil, quickSend: quickSend)
                entry["appkitBandVariance"] = appkitBands
                for (band, ok) in appkitBands {
                    checks["\(scenario)-appkit-\(band)"] = ok
                }
            } else {
                checks["\(scenario)-appkitBitmap"] = false
            }

            // 2. Full 2x Retina window composite (window.backgroundColor + layer tree + terminal glyphs)
            if let composite = renderComposite(window: window, root: root) {
                if let png = composite.representation(using: .png, properties: [:]) {
                    try? png.write(to: snapshotDir.appendingPathComponent("\(scenario)-composite.png"))
                }
                let compBands = bandVariance(in: composite, root: root, toolbarHost: toolbarHost, linkBar: linkBar, sidebar: sidebarVisible ? sidebar : nil, tabStrip: tabStrip, terminal: metal ? nil : terminal, quickSend: quickSend)
                entry["compositeBandVariance"] = compBands
                for (band, ok) in compBands {
                    checks["\(scenario)-composite-\(band)"] = ok
                }
            } else {
                checks["\(scenario)-compositeBitmap"] = false
            }

            // 3. GPU Metal presentation assertion when metal == true
            if metal, let terminal {
                checks["\(scenario)-metalActive"] = terminal.isUsingMetalRenderer
                if window.occlusionState.contains(.visible) {
                    checks["\(scenario)-metalPresentedFrames"] = terminal.metalRendererStatus.presentedFrameCount > 0
                }
            }

            // 4. Layout geometry invariants
            if let toolbarHost {
                let tbRect = toolbarHost.convert(toolbarHost.bounds, to: nil)
                let lbRect = linkBar.convert(linkBar.bounds, to: nil)
                let headerVisible = theme == .classic ? !(toolbar?.isHidden ?? true) : !(workspace.modernHeaderBar?.isHidden ?? true)
                checks["\(scenario)-toolbarVisible"] = !toolbarHost.isHiddenOrHasHiddenAncestor && tbRect.height == theme.toolbarHeight && headerVisible
                checks["\(scenario)-linkBarVisible"] = !linkBar.isHiddenOrHasHiddenAncestor && lbRect.height == theme.linkBarHeight
                if sidebarVisible, let tabStrip {
                    let sbRect = sidebar.convert(sidebar.bounds, to: nil)
                    let tsRect = tabStrip.convert(tabStrip.bounds, to: nil)
                    checks["\(scenario)-tabStripPeerWithTerminal"] = tsRect.minX >= sbRect.maxX - 2 && abs(sbRect.maxY - tsRect.maxY) <= 2
                    if theme.usesInsetWorkspaceCards {
                        checks["\(scenario)-floatingCardsInset"] = abs((tsRect.minX - sbRect.maxX) - 6) <= 1.5 &&
                            workspace.workspaceCardsHost?.leftCard.layer?.cornerRadius == 9 &&
                            workspace.workspaceCardsHost?.rightCard.layer?.cornerRadius == 9
                    }
                }
            }

            diagnostics.append(entry)
        }

        func regionHasRenderedDetail(_ rep: NSBitmapImageRep, normalizedRect: NSRect) -> Bool {
            let pw = rep.pixelsWide, ph = rep.pixelsHigh
            let minX = max(4, Int(round(normalizedRect.minX * CGFloat(pw))))
            let maxX = min(pw - 4, Int(round(normalizedRect.maxX * CGFloat(pw))))
            let minY = max(2, Int(round(normalizedRect.minY * CGFloat(ph))))
            let maxY = min(ph - 2, Int(round(normalizedRect.maxY * CGFloat(ph))))
            guard maxX > minX + 10, maxY > minY + 6 else { return false }
            guard let base = rep.colorAt(x: minX + 2, y: minY + 2)?.usingColorSpace(.sRGB) else { return false }
            var distinctCount = 0
            let stepX = max(1, min(14, (maxX - minX) / 80))
            let stepY = max(1, min(10, (maxY - minY) / 32))
            for y in stride(from: minY, to: maxY, by: stepY) {
                for x in stride(from: minX, to: maxX, by: stepX) {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let diff = abs(c.redComponent - base.redComponent) + abs(c.greenComponent - base.greenComponent) + abs(c.blueComponent - base.blueComponent) + abs(c.alphaComponent - base.alphaComponent)
                    if diff > 0.12 {
                        distinctCount += 1
                    }
                }
            }
            return distinctCount >= 6
        }

        func bandVariance(in rep: NSBitmapImageRep, root: NSView, toolbarHost: NSView?, linkBar: NSView, sidebar: NSView?, tabStrip: NSView?, terminal: NSView?, quickSend: NSView) -> [String: Bool] {
            var out = [String: Bool]()
            func norm(_ view: NSView) -> NSRect {
                let r = view.convert(view.bounds, to: root)
                let H = root.bounds.height, W = root.bounds.width
                return NSRect(x: r.minX / W, y: (H - r.maxY) / H, width: r.width / W, height: r.height / H)
            }
            if let toolbarHost { out["toolbar"] = regionHasRenderedDetail(rep, normalizedRect: norm(toolbarHost)) }
            out["linkBar"] = regionHasRenderedDetail(rep, normalizedRect: norm(linkBar))
            if let sidebar { out["sidebar"] = regionHasRenderedDetail(rep, normalizedRect: norm(sidebar)) }
            if let tabStrip { out["tabStrip"] = regionHasRenderedDetail(rep, normalizedRect: norm(tabStrip)) }
            if let terminal { out["terminal"] = regionHasRenderedDetail(rep, normalizedRect: norm(terminal)) }
            out["quickSend"] = regionHasRenderedDetail(rep, normalizedRect: norm(quickSend))
            return out
        }

        func saveWindowSnapshot(_ targetWindow: NSWindow, name: String) -> Bool {
            guard let root = targetWindow.contentView else { return false }
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
            targetWindow.displayIfNeeded()
            CATransaction.flush()
            guard let rep = renderComposite(window: targetWindow, root: root),
                  let png = rep.representation(using: .png, properties: [:]) else { return false }
            do {
                try png.write(to: snapshotDir.appendingPathComponent("\(name)-composite.png"))
                return regionHasRenderedDetail(rep, normalizedRect: NSRect(x: 0.04, y: 0.04, width: 0.92, height: 0.92))
            } catch {
                return false
            }
        }

        func captureCarbonSignalPopupsAndDetails() {
            guard let mainWindow = workspace.window else { return }
            var cfg = workspace.configuration
            cfg.preferences.interfaceTheme = .dark
            if let recommended = WorkspaceVisualTheme.carbonSignal.recommendedTerminalScheme {
                if let idx = cfg.preferences.customColorSchemes.firstIndex(where: { $0.id == recommended.id }) {
                    cfg.preferences.customColorSchemes[idx] = recommended
                } else {
                    cfg.preferences.customColorSchemes.append(recommended)
                }
                cfg.preferences.colorSchemeID = recommended.id
            }
            _ = workspace.saveConfiguration(cfg)
            ApplicationAppearance.apply(.dark)
            WorkspaceVisualThemePreferences.apply(theme: .carbonSignal, syncDockIcon: true)
            workspace.setSessionSidebarVisible(true, focusSearch: false)
            workspace.sessionSidebar.outline.expandItem(nil, expandChildren: true)
            workspace.tabs.flatMap { $0.layout.panes }.forEach {
                $0.apply(workspace.configuration.preferences)
                $0.prepareForDisplay()
            }
            workspace.refreshTerminalChrome()

            // A. Split panes + Search Panel + ZMODEM Progress + Broadcast QuickSend + Multiple Tabs
            if let modern = workspace.modernHeaderBar {
                checks["carbon-fusedTitlebarActive"] = mainWindow.styleMask.contains(.fullSizeContentView) && mainWindow.titleVisibility == .hidden
                checks["carbon-idleUpdateHidden"] = modern.updatePill.isHidden
                let unifiedMenu = workspace.buildUnifiedViewLayoutMenu()
                checks["carbon-unifiedViewMenuComplete"] = unifiedMenu.items.contains(where: { $0.title == "新建标签组…" })
                    && unifiedMenu.items.contains(where: { $0.title == TabArrangement.tiled.title })
                if let grp = try? workspace.createTabGroup(name: "巡检组") {
                    let groupedMenu = workspace.buildUnifiedViewLayoutMenu()
                    let sub = groupedMenu.items.first { $0.title == "拆分为独立标签组并排" }?.submenu
                    checks["carbon-groupedViewMenuCheckmark"] = sub?.items.contains(where: { $0.state == .on }) == true
                    workspace.dissolveTabGroup(grp.id)
                }
                WorkspaceVisualThemePreferences.apply(theme: .classic, syncDockIcon: false)
                mainWindow.contentView?.layoutSubtreeIfNeeded()
                checks["classic-roundtripRestoresNativeTitlebar"] = !mainWindow.styleMask.contains(.fullSizeContentView) &&
                    mainWindow.titleVisibility == .visible &&
                    modern.isHidden &&
                    workspace.topToolbar?.isHidden == false
                WorkspaceVisualThemePreferences.apply(theme: .carbonSignal, syncDockIcon: true)
                mainWindow.contentView?.layoutSubtreeIfNeeded()

                for testWidth in [1220, 980, 780] {
                    mainWindow.setFrame(NSRect(x: 100, y: 100, width: CGFloat(testWidth), height: 760), display: true)
                    mainWindow.contentView?.layoutSubtreeIfNeeded()
                    modern.layoutSubtreeIfNeeded()
                    checks["carbon-headerNeverCollapses-\(testWidth)"] = !modern.isHidden && modern.bounds.height == ModernHeaderToolbarView.barHeight && !modern.quickOmnibar.isHidden
                    let topLevelControls: [NSView] = [
                        modern.sidebarButton, modern.catalogButton, modern.newSessionButton, modern.localTerminalButton, modern.filesButton,
                        modern.quickOmnibar, modern.activeRecordPill, modern.activeSyncInputPill,
                        modern.layoutCapsule, modern.sessionToolsCapsule, modern.mcpButton, modern.updatePill, modern.systemCapsule
                    ].filter { !$0.isHidden && $0.frame.width > 0 }
                    let rects = topLevelControls.map { $0.frame }
                    let noOverlap = rects.enumerated().allSatisfy { idx, r in
                        rects.dropFirst(idx + 1).allSatisfy { !r.insetBy(dx: 0.5, dy: 0.5).intersects($0.insetBy(dx: 0.5, dy: 0.5)) }
                    }
                    checks["carbon-headerNoOverlap-\(testWidth)"] = noOverlap
                    if let zoomBtn = mainWindow.standardWindowButton(.zoomButton) {
                        let zoomRect = zoomBtn.convert(zoomBtn.bounds, to: nil)
                        let sbRect = modern.sidebarButton.convert(modern.sidebarButton.bounds, to: nil)
                        checks["carbon-trafficLightAligned-\(testWidth)"] = zoomRect.maxX <= sbRect.minX - 4 && abs(zoomRect.midY - sbRect.midY) <= 3
                    }
                    if testWidth == 1220 {
                        checks["carbon-header-1220-rendered"] = saveWindowSnapshot(mainWindow, name: "carbon-signal-header-1220")
                    } else if testWidth == 780 {
                        checks["carbon-header-780-rendered"] = saveWindowSnapshot(mainWindow, name: "carbon-signal-header-780-compact")
                    }
                }
                mainWindow.setFrame(NSRect(x: 120, y: 120, width: 1180, height: 788), display: true)
                mainWindow.contentView?.layoutSubtreeIfNeeded()
            }

            workspace.splitVertical()
            workspace.newBlankTab()
            if workspace.tabs.count >= 2 {
                workspace.select(workspace.tabs[0], focus: true)
            }
            if let tab = workspace.selectedTab {
                let panes = tab.layout.panes
                if let p0 = panes.first {
                    p0.terminal.feed(text: "\u{1b}[0m\u{1b}[2J\u{1b}[H\u{1b}[32moshell@core-gw-01\u{1b}[0m:\u{1b}[34m/etc/nginx\u{1b}[0m$ kubectl get pods -n ingress\r\nNAME                          READY   STATUS    RESTARTS   AGE\r\ningress-gw-7c8d9f6b4-2k9lm    \u{1b}[32m1/1     Running\u{1b}[0m   0          14d\r\ningress-gw-7c8d9f6b4-9x4qp    \u{1b}[32m1/1     Running\u{1b}[0m   0          14d\r\n")
                    p0.searchPanel.query.stringValue = "Running"
                    p0.searchPanel.show(prefillSelection: false, performSearch: true)
                }
                if panes.count > 1 {
                    let p1 = panes[1]
                    p1.terminal.feed(text: "\u{1b}[0m\u{1b}[2J\u{1b}[H\u{1b}[32moshell@k8s-master\u{1b}[0m:\u{1b}[34m~/releases\u{1b}[0m$ sz release-2026.12.tar.zst\r\n")
                    var zp = ZmodemProgress()
                    zp.filename = "release-2026.12.tar.zst"
                    zp.bytes = 68_400_000
                    zp.total = 100_000_000
                    zp.bytesPerSecond = 18_500_000
                    p1.transferProgress.update(zp, direction: .download)
                }
            }
            workspace.chooseQuickSendScope(.all)
            workspace.quickSendBar.field.stringValue = "kubectl rollout status deploy/ingress-gw"
            checks["carbon-split-overlays-rendered"] = saveWindowSnapshot(mainWindow, name: "carbon-signal-split-overlays")

            // Hide search/zmodem and restore single scope
            workspace.selectedTab?.layout.panes.forEach {
                $0.searchPanel.hide()
                $0.transferProgress.hide()
            }
            workspace.chooseQuickSendScope(.current)

            // B. SettingsWindow (Appearance page)
            let prevIntercept = AppTestHarness.interceptModals
            let prevSettings = AppTestHarness.presentSettings
            let prevAlert = AppTestHarness.presentAlert
            AppTestHarness.interceptModals = true
            AppTestHarness.presentSettings = { settingsWindow, _ in
                PopupPresentation.applyAppearance(NSAppearance(named: .darkAqua), to: settingsWindow)
                self.checks["carbon-settings-rendered"] = self.saveWindowSnapshot(settingsWindow, name: "carbon-signal-settings")
                PopupPresentation.detach(settingsWindow)
                return .cancel
            }
            workspace.editPreferences(appearanceSelected: true, storageSelected: false)

            // C. SessionManager window
            let manager = SessionManager(workspace: workspace)
            if let mgrWindow = manager.window {
                PopupPresentation.applyAppearance(NSAppearance(named: .darkAqua), to: mgrWindow)
                mgrWindow.contentView?.layoutSubtreeIfNeeded()
                if let table = descendants(mgrWindow.contentView!).compactMap({ $0 as? NSTableView }).first, table.numberOfRows > 1 {
                    table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
                }
                checks["carbon-session-manager-rendered"] = saveWindowSnapshot(mgrWindow, name: "carbon-signal-session-manager")
                manager.close()
            }

            // D. SessionEditor (PopupAlert)
            AppTestHarness.presentAlert = { alert in
                (alert as? PopupAlert)?.prepareForPresentation()
                PopupPresentation.applyAppearance(NSAppearance(named: .darkAqua), to: alert.window)
                self.checks["carbon-session-editor-rendered"] = self.saveWindowSnapshot(alert.window, name: "carbon-signal-session-editor-alert")
                PopupPresentation.detach(alert.window)
                return .alertSecondButtonReturn
            }
            if let sampleProfile = workspace.configuration.profiles.first {
                _ = Dialogs.session(sampleProfile, profiles: workspace.configuration.profiles, directories: workspace.configuration.directories)
            }

            // E. QuickSessionPicker (Cmd+K PopupAlert)
            AppTestHarness.presentAlert = { alert in
                (alert as? PopupAlert)?.prepareForPresentation()
                PopupPresentation.applyAppearance(NSAppearance(named: .darkAqua), to: alert.window)
                self.checks["carbon-quick-switcher-rendered"] = self.saveWindowSnapshot(alert.window, name: "carbon-signal-quick-switcher-alert")
                PopupPresentation.detach(alert.window)
                return .alertSecondButtonReturn
            }
            let pickerEntries = [
                QuickSessionEntry(paneID: UUID(), profileID: workspace.configuration.profiles[0].id, title: "已打开 · core-gw-01", detail: "SSH · ops@10.0.1.11:22 · /生产集群/核心网关", searchText: "core-gw-01 10.0.1.11"),
                QuickSessionEntry(paneID: nil, profileID: workspace.configuration.profiles[1].id, title: "k8s-master", detail: "SSH · root@10.0.1.20:22 · /生产集群", searchText: "k8s-master 10.0.1.20"),
                QuickSessionEntry(paneID: nil, profileID: workspace.configuration.profiles[2].id, title: "db-replica", detail: "SSH · dba@10.0.2.15:22 · /基础运维", searchText: "db-replica 10.0.2.15")
            ]
            _ = QuickSessionPicker(entries: pickerEntries).run()

            AppTestHarness.presentSettings = prevSettings
            AppTestHarness.presentAlert = prevAlert
            AppTestHarness.interceptModals = prevIntercept

            // F. TabSessionInfoPanel hover card
            let infoPanel = TabSessionInfoPanel(
                title: "core-gw-01 · 生产集群/核心网关",
                fields: [
                    TabSessionField(id: "host", title: "主机地址", value: "10.0.1.11"),
                    TabSessionField(id: "peer", title: "连接 IP", value: "10.0.1.11:22"),
                    TabSessionField(id: "user", title: "登录用户", value: "ops"),
                    TabSessionField(id: "proto", title: "会话协议", value: "SSH 终端")
                ],
                details: "SSH-2.0-OpenSSH_9.8 · ed25519"
            )
            infoPanel.window.appearance = NSAppearance(named: .darkAqua)
            infoPanel.applyVisualTheme()
            if let copyBtn = descendants(infoPanel.window.contentView!).compactMap({ $0 as? NSButton }).first(where: { $0.identifier?.rawValue == "tab.info.copy.host" }) {
                copyBtn.performClick(nil)
            }
            checks["carbon-tab-info-rendered"] = saveWindowSnapshot(infoPanel.window, name: "carbon-signal-tab-info")
            infoPanel.close()

            // G. SyncStatusWindow
            if let sync = workspace.windowCoordinator?.webDAV {
                let syncWin = SyncStatusWindow(sync: sync, configure: {})
                if let win = syncWin.window {
                    PopupPresentation.applyAppearance(NSAppearance(named: .darkAqua), to: win)
                    checks["carbon-sync-window-rendered"] = saveWindowSnapshot(win, name: "carbon-signal-sync-window")
                    win.close()
                }
            }

            // H. MCP Control Center docked panel
            workspace.getAIAssistant().show()
            checks["carbon-mcp-panel-rendered"] = saveWindowSnapshot(mainWindow, name: "carbon-signal-mcp-panel")
            workspace.getAIAssistant().hide()

            // I. Welcome Launchpad empty state (close all open tabs cleanly)
            AppTestHarness.interceptModals = true
            AppTestHarness.presentAlert = { _ in .alertFirstButtonReturn }
            for _ in 0..<(workspace.tabs.count + 2) where !workspace.tabs.isEmpty {
                workspace.closeTab()
            }
            AppTestHarness.presentAlert = prevAlert
            AppTestHarness.interceptModals = prevIntercept
            checks["carbon-welcome-rendered"] = saveWindowSnapshot(mainWindow, name: "carbon-signal-welcome")
        }

        func finish() {
            let passed = !checks.isEmpty && checks.values.allSatisfy { $0 }
            let report: [String: Any] = [
                "passed": passed,
                "checks": checks,
                "diagnostics": diagnostics
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: outputURL)
            }
            workspace.shutdown()
            Self.active = nil
            NSApp.terminate(nil)
        }

        static var active: Runner?
    }

    static func run(_ workspace: WorkspaceController) {
        guard let output = ProcessInfo.processInfo.environment["OSHELL_VISUAL_THEMES_OUTPUT"] else { return }
        let runner = Runner(workspace: workspace, outputPath: output)
        Runner.active = runner
        runner.start()
    }
}
