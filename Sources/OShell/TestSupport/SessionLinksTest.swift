// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

private final class SessionLinkDragFixture: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation { [.move, .link] }
    var draggingLocation: NSPoint = .zero
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    let draggingPasteboard = NSPasteboard(name: .init("OShell.LinksCatalogTest." + UUID().uuidString))
    var draggingSource: Any?
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    deinit { draggingPasteboard.releaseGlobally() }
}

enum SessionLinksTest {
    static func run(_ controller: WorkspaceController) {
        var checks = [String: Bool]()
        var titles = (try? SessionTitleSettings.load()) ?? .init()
        titles.confirmTabClose = false; try? titles.save()
        var first = SessionProfile.local; first.name = "开发终端"
        var second = SessionProfile.local; second.name = "运维终端"
        var config = controller.configuration; config.preferences.metal = false
        config.profiles = [first, second]
        config.sessionLinks.add(profileID: first.id, name: "开发机")
        config.sessionLinks.add(profileID: second.id, name: "运维机", folder: "运维/内网")
        config.sessionLinks.folders.append("空文件夹")
        checks["saveConfiguration"] = controller.saveConfiguration(config)
        checks["addButtonDisabledWithoutSelection"] = !controller.sessionLinkBar.addButton.isEnabled
        controller.open(first); let source = controller.selectedTab!
        controller.open(second); let selected = controller.selectedTab!
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let addRevision = controller.configurationRevision
        controller.sessionLinkBar.addButton.performClick(nil)
        checks["leftButtonDirectlyAddsSelectedSessionToRoot"] = controller.configurationRevision > addRevision && controller.configuration.sessionLinks.entries.contains { $0.profileID == second.id && $0.folder.isEmpty && $0.name == second.name }
        checks["additionNeedsNoModal"] = NSApp.modalWindow == nil
        controller.select(source)
        let duplicateRevision = controller.configurationRevision
        controller.sessionLinkBar.addButton.performClick(nil)
        checks["duplicateRetainsExistingAlias"] = controller.configurationRevision == duplicateRevision && controller.configuration.sessionLinks.entries.first?.name == "开发机"
        checks["leftButtonAddsReferenceWithoutDuplicatingSession"] = controller.configuration.profiles == [first, second] && controller.configuration.sessionLinks.entries.count == 3
        controller.select(selected)
        let strip = descendants(controller.window!.contentView!).compactMap { $0 as? TabStripView }.first!
        let item = strip.items.first { $0.id == source.id }!
        let context = item.selectButton.makeMenu?()
        checks["tabTitleContextUsesClickedTab"] = context?.items.first { $0.title == "添加到快捷链接…" }?.representedObject as? UUID == source.id
        checks["rightClickDoesNotChangeSelection"] = controller.selectedTab === selected
        checks["tabBackgroundHasSameContext"] = item.makeMenu?()?.items.contains { $0.title == "添加到快捷链接…" } == true
        if let entry = context?.items.first(where: { $0.title == "添加到快捷链接…" }) { _ = NSApp.sendAction(entry.action!, to: entry.target, from: entry) }
        checks["realAddActionAvoidsDuplicates"] = controller.configuration.sessionLinks.entries.count == 3 && controller.configuration.sessionLinks.entries.first?.profileID == first.id
        checks["rightClickAddsWithoutModalOrSelectionChange"] = NSApp.modalWindow == nil && controller.selectedTab === selected
        let bar = controller.sessionLinkBar
        checks["rootLinksAndFoldersFlattened"] = Set(bar.buttons.map(\.title)) == Set(["开发机", "运维终端", "运维", "空文件夹"])
        checks["folderHasNestedSession"] = controller.sessionLinkMenu(folder: "运维").items.first?.submenu?.items.first?.title == "运维机"
        let id = controller.configuration.sessionLinks.entries[0].id
        checks["emptyAreaMenuMatchesRequestedActions"] = controller.sessionLinkContextMenu(nil).items.filter { !$0.isSeparatorItem }.map(\.title) == ["添加链接", "新增文件夹", "打开 Links 文件夹", "隐藏链接栏"]
        let beforeDrag = controller.configuration, tabCountBeforeDrag = controller.tabs.count
        func drag(_ source: SessionLinkBar.Target, onto target: SessionLinkBar.Target, fraction: CGFloat) -> SessionLinkDragFixture {
            controller.window?.contentView?.layoutSubtreeIfNeeded(); bar.layoutSubtreeIfNeeded()
            let info = SessionLinkDragFixture()
            info.draggingDestinationWindow = controller.window
            let button = bar.buttons.first { $0.destination == source }!
            let destination = bar.buttons.first { $0.destination == target }!
            info.draggingSource = button
            info.draggingPasteboard.setString(source.key, forType: SessionLinkBar.pasteboardType)
            info.draggingLocation = destination.convert(NSPoint(x: destination.bounds.width * fraction, y: destination.bounds.midY), to: nil)
            return info
        }
        let reorder = drag(.link(id), onto: bar.buttons.first!.destination, fraction: 0.1)
        checks["folderEdgeAcceptsReorder"] = bar.updateDrop(reorder) == .move && bar.performDrop(reorder)
        checks["linkCanPrecedeFolders"] = bar.buttons.first?.destination == .link(id) && controller.configuration.sessionLinks.entries.first?.folder == ""
        checks["toolbarAndOverflowUseSameOrder"] = controller.sessionLinkMenu(folder: "").items.first?.title == "开发机"
        checks["reorderedPositionPersists"] = (try? controller.store.load().sessionLinks.orderedRootItems) == controller.configuration.sessionLinks.orderedRootItems
        let selfDrop = drag(.link(id), onto: .link(id), fraction: 0.1)
        checks["selfDropIsNoOp"] = bar.updateDrop(selfDrop).isEmpty && !bar.performDrop(selfDrop)
        let folderReorder = drag(.folder("运维"), onto: .link(id), fraction: 0.1)
        checks["foldersCanAlsoReorder"] = bar.performDrop(folderReorder) && bar.buttons.first?.destination == .folder("运维")
        let invalid = drag(.link(id), onto: .folder("空文件夹"), fraction: 0.5)
        invalid.draggingPasteboard.setString("link:" + UUID().uuidString, forType: SessionLinkBar.pasteboardType)
        checks["mismatchedPayloadRejected"] = !bar.performDrop(invalid)
        let foreign = drag(.link(id), onto: .folder("空文件夹"), fraction: 0.5)
        foreign.draggingSource = NSObject()
        checks["foreignDragRejected"] = bar.updateDrop(foreign).isEmpty && !bar.performDrop(foreign)
        let intoFolder = drag(.link(id), onto: .folder("空文件夹"), fraction: 0.5)
        checks["folderCenterAcceptsMove"] = bar.updateDrop(intoFolder) == .move && bar.performDrop(intoFolder)
        checks["folderDropMovesOnlyReference"] = controller.configuration.sessionLinks.entries.first { $0.id == id }?.folder == "空文件夹" && controller.configuration.profiles == beforeDrag.profiles
        checks["folderDropUpdatesBarAndMenu"] = !bar.buttons.contains { $0.destination == .link(id) } && controller.sessionLinkMenu(folder: "空文件夹").items.contains { $0.title == "开发机" }
        checks["staleDragRejectedAfterMove"] = !bar.performDrop(intoFolder)
        checks["dragDoesNotOpenOrSelectSessions"] = controller.tabs.count == tabCountBeforeDrag && controller.selectedTab === selected
        checks["folderMovePersists"] = (try? controller.store.load().sessionLinks.entries) == controller.configuration.sessionLinks.entries
        func menuDrag(_ sourceID: UUID, folder: String, onto target: SessionLinkBar.Target?, fraction: CGFloat = 0.1) -> SessionLinkDragFixture {
            controller.window?.contentView?.layoutSubtreeIfNeeded(); bar.layoutSubtreeIfNeeded()
            let menu = controller.sessionLinkMenu(folder: folder)
            let button = menu.items.first { ($0.representedObject as? UUID) == sourceID }!.view as! SessionLinkBar.LinkButton
            let info = SessionLinkDragFixture(); info.draggingDestinationWindow = controller.window
            info.draggingSource = button; info.draggingPasteboard.setString(SessionLinkItem.link(sourceID).key, forType: SessionLinkBar.pasteboardType)
            if let target, let destination = bar.buttons.first(where: { $0.destination == target }) {
                info.draggingLocation = destination.convert(NSPoint(x: destination.bounds.width * fraction, y: destination.bounds.midY), to: nil)
            } else if let last = bar.buttons.last {
                info.draggingLocation = last.convert(NSPoint(x: last.bounds.maxX + 12, y: last.bounds.midY), to: nil)
            }
            return info
        }
        let nestedID = controller.configuration.sessionLinks.entries.first { $0.folder == "运维/内网" }!.id
        let nestedMenu = controller.sessionLinkMenu(folder: "运维/内网")
        checks["nestedMenuLinkIsDraggable"] = nestedMenu.items.first?.view is SessionLinkBar.LinkButton
        let outOfFolder = menuDrag(id, folder: "空文件夹", onto: .folder("运维"))
        checks["menuLinkCanMoveOutBeforeRootFolder"] = bar.updateDrop(outOfFolder) == .move && bar.performDrop(outOfFolder)
        checks["menuMovePreservesIdentityAndPosition"] = bar.buttons.first?.destination == .link(id) && controller.configuration.sessionLinks.entries.first { $0.id == id }?.folder == ""
        checks["menuMoveKeepsOriginalProfileAndSessions"] = controller.configuration.profiles == beforeDrag.profiles && controller.tabs.count == tabCountBeforeDrag && controller.selectedTab === selected
        checks["completedMenuDragCannotBeReplayed"] = !bar.performDrop(outOfFolder)
        checks["menuMoveOrderPersists"] = (try? controller.store.load().sessionLinks.orderedRootItems) == controller.configuration.sessionLinks.orderedRootItems
        let crossFolder = menuDrag(nestedID, folder: "运维/内网", onto: .folder("空文件夹"), fraction: 0.5)
        checks["nestedMenuLinkCanMoveToAnotherFolder"] = bar.performDrop(crossFolder) && controller.configuration.sessionLinks.entries.first { $0.id == nestedID }?.folder == "空文件夹"
        let duplicateRoot = menuDrag(nestedID, folder: "空文件夹", onto: nil)
        let beforeRejectedRoot = controller.configurationRevision
        checks["existingRootReferenceRejectsMoveAtomically"] = bar.updateDrop(duplicateRoot).isEmpty && !bar.performDrop(duplicateRoot) && controller.configurationRevision == beforeRejectedRoot
        var noDuplicate = controller.configuration
        noDuplicate.sessionLinks.entries.removeAll { $0.profileID == second.id && $0.folder.isEmpty }
        _ = controller.saveConfiguration(noDuplicate)
        let toEnd = menuDrag(nestedID, folder: "空文件夹", onto: nil)
        checks["menuLinkCanMoveToEmptyTrailingSpace"] = bar.updateDrop(toEnd) == .move && bar.performDrop(toEnd) && bar.buttons.last?.destination == .link(nestedID)
        checks["emptySourceFoldersRemain"] = controller.configuration.sessionLinks.allFolders.contains("空文件夹") && controller.configuration.sessionLinks.allFolders.contains("运维/内网")
        let movedMenu = controller.sessionLinkMenu(folder: "")
        let clickable = movedMenu.items.first { ($0.representedObject as? UUID) == nestedID }?.view as? SessionLinkBar.LinkButton
        clickable?.performClick(nil)
        checks["menuRowClickStillConnects"] = controller.tabs.count == tabCountBeforeDrag + 1 && controller.selectedTab?.activePane.profile.id == second.id
        controller.closeTab(); controller.select(selected)
        var duplicateTarget = beforeDrag
        duplicateTarget.sessionLinks.add(profileID: first.id, name: "已有引用", folder: "空文件夹")
        _ = controller.saveConfiguration(duplicateTarget)
        let duplicateDrop = drag(.link(id), onto: .folder("空文件夹"), fraction: 0.5)
        let rejectedRevision = controller.configurationRevision
        checks["duplicateInFolderRejectedAtomically"] = bar.updateDrop(duplicateDrop).isEmpty && !bar.performDrop(duplicateDrop) && controller.configurationRevision == rejectedRevision
        _ = controller.saveConfiguration(beforeDrag)
        let originalCount = controller.tabs.count
        bar.buttons.first { $0.destination == .link(id) }?.performClick(nil)
        checks["buttonOpensNewSession"] = controller.tabs.count == originalCount + 1 && controller.selectedTab?.activePane.profile.id == first.id
        // Links resolve fresh configuration, not the old pane's connection snapshot.
        var updated = controller.configuration; updated.profiles[0].name = "更新后的配置"
        checks["saveUpdatedProfile"] = controller.saveConfiguration(updated)
        controller.openSessionLink(id)
        checks["linkUsesLatestProfile"] = controller.selectedTab?.activePane.profile.name == "更新后的配置"
        let move = controller.sessionLinkContextMenu(.link(id)).items.first { $0.title == "移动到" }?.submenu?.items.first { $0.title == "运维/内网" }
        if let move, let action = move.action { _ = NSApp.sendAction(action, to: move.target, from: move) }
        checks["moveLinkToFolder"] = controller.configuration.sessionLinks.entries.first { $0.id == id }?.folder == "运维/内网" && !bar.buttons.contains { $0.destination == .link(id) }
        checks["folderLinksHaveManagementActions"] = controller.sessionLinkContextMenu(.folder("运维")).items.contains { $0.title == "管理链接" }
        controller.toggleSessionLinkBar()
        checks["hideReturnsTerminalSpace"] = bar.isHidden && controller.sessionLinkHeight.constant == 0
        checks["hiddenStatePersists"] = (try? controller.store.load().sessionLinks.visible) == false
        controller.toggleSessionLinkBar()
        checks["showRestoresBar"] = !bar.isHidden && controller.sessionLinkHeight.constant == 30
        controller.newBlankTab(); let blank = controller.selectedTab!
        checks["blankTabCannotBeMistakenForSavedConnection"] = !bar.addButton.isEnabled
        controller.closeTab(); controller.select(source)
        checks["selectedSessionReenablesAddButton"] = bar.addButton.isEnabled && bar.addButton.image != nil && !controller.tabs.contains { $0 === blank }
        if let group = try? controller.createTabGroup(name: "链接按钮空组") {
            checks["emptyGroupDisablesAddButton"] = !bar.addButton.isEnabled
            controller.select(source); checks["switchingGroupUpdatesAddButton"] = bar.addButton.isEnabled
            controller.dissolveTabGroup(group.id)
        }
        var many = controller.configuration
        for index in 0..<22 {
            var profile = SessionProfile.local; profile.name = "测试会话 \(index)"
            many.profiles.append(profile); many.sessionLinks.add(profileID: profile.id, name: "测试会话 \(index) · 很长的链接名称")
        }
        _ = controller.saveConfiguration(many)
        for width in [760, 1180] {
            controller.window?.setContentSize(NSSize(width: width, height: 600)); controller.window?.contentView?.layoutSubtreeIfNeeded()
            if let scroll = bar.subviews.compactMap({ $0 as? NSScrollView }).first {
                let fixed = bar.addButton.frame
                scroll.contentView.scroll(to: NSPoint(x: max(0, (scroll.documentView?.bounds.width ?? 0) - scroll.contentSize.width), y: 0)); scroll.reflectScrolledClipView(scroll.contentView)
                checks["addButtonFixedBeforeScrollableLinks\(width)"] = bar.addButton.frame == fixed && fixed.minX == 6 && fixed.maxX < scroll.frame.minX && bar.bounds.contains(fixed)
            }
            checks["singleRow\(width)"] = bar.buttons.allSatisfy { $0.frame.minY == 2 && $0.frame.height == 26 && $0.frame.width <= 220 }
            checks["overflowMenu\(width)"] = descendants(bar).compactMap { $0 as? NSPopUpButton }.first?.menu?.items.count == 26
            let root = controller.window!.contentView!
            let linkFrame = bar.convert(bar.bounds, to: root), tabFrame = strip.convert(strip.bounds, to: root)
            checks["barAboveTabs\(width)"] = linkFrame.minY >= tabFrame.maxY && root.bounds.contains(linkFrame)
        }
        let remove = controller.sessionLinkContextMenu(.link(id)).items.first { $0.title == "从快捷链接移除" }!
        _ = NSApp.sendAction(remove.action!, to: remove.target, from: remove)
        checks["removingLinkKeepsProfile"] = controller.configuration.profiles.contains { $0.id == first.id } && !controller.configuration.sessionLinks.entries.contains { $0.id == id }
        var deleted = controller.configuration; deleted.profiles.removeAll { $0.id == second.id }; _ = controller.saveConfiguration(deleted)
        checks["deletedProfilesRemoveStaleLinks"] = !controller.configuration.sessionLinks.entries.contains { $0.profileID == second.id }
        checks["restartPreservesLinks"] = (try? controller.store.load().sessionLinks.entries) == controller.configuration.sessionLinks.entries
        checkConnectionMenus(controller, checks: &checks)
        let report: [String: Any] = ["passed": checks.values.allSatisfy { $0 }, "checks": checks]
        if let path = ProcessInfo.processInfo.environment["OSHELL_SESSION_LINKS_OUTPUT"] {
            try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path))
        }
        print(report); controller.shutdown(); NSApp.terminate(nil)
    }

    private static func checkConnectionMenus(_ controller: WorkspaceController, checks: inout [String: Bool]) {
        let sources: [SessionProfile] = [SessionKind.ssh, .sftp, .ftp, .local].map { kind in
            var profile = SessionProfile(name: kind.title + " 原会话", group: "来源", kind: kind, host: "192.0.2.10")
            profile.quickConnect = kind != .ftp
            return profile
        }
        let actual = sources.map { source -> SessionProfile in
            var profile = source; profile.id = UUID(); profile.group = "Links/混合"; profile.quickConnect = true
            return profile
        }
        var config = controller.configuration; config.profiles = sources + actual; config.directories = []
        config.sessionLinks = SessionLinks(); config.sessionLinks.folders = ["空目录"]
        for profile in sources {
            config.sessionLinks.add(profileID: profile.id, name: profile.kind.title + " 引用", folder: "仅引用/内层")
            config.sessionLinks.add(profileID: profile.id, name: profile.kind.title + " 引用", folder: "混合")
        }
        config.sessionLinks.add(profileID: sources[3].id, name: "根目录引用")
        controller.quickMenu = NSMenu()
        checks["menuFixtureSaved"] = controller.saveConfiguration(config)
        let savedData = try? Data(contentsOf: controller.store.url)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func submenu(_ menu: NSMenu?, _ path: [String]) -> NSMenu? {
            path.reduce(menu) { parent, title in parent?.items.first(where: { $0.title == title })?.submenu }
        }
        let toolbar = controller.window?.contentView.flatMap { root in
            descendants(root).first { $0.identifier?.rawValue == "toolbar.quickConnect" } as? NSPopUpButton
        }
        for (name, menu) in [("menubar", controller.quickMenu), ("toolbar", toolbar?.menu)] {
            let links = submenu(menu, ["Links"]), nested = submenu(menu, ["Links", "仅引用", "内层"])
            checks[name + "IncludesReferenceOnlyTree"] = nested?.items.count == sources.count
            checks[name + "IncludesRootReference"] = links?.items.contains { $0.title == "根目录引用" } == true
            checks[name + "OmitsEmptyDirectories"] = links != nil && links?.items.contains { $0.title == "空目录" } == false
            checks[name + "KeepsOriginalQuickConnectFilter"] = submenu(menu, ["来源"])?.items.contains { $0.title == sources[2].name } == false
            for source in sources {
                let item = nested?.items.first { $0.title == source.kind.title + " 引用" }
                checks[name + "Reference-" + source.kind.rawValue] = item?.representedObject as? UUID == source.id && item?.image === SessionListIcon.session(source.kind, shortcut: true).menuImage()
            }
        }
        let mixed = controller.sessionLinkMenu(folder: "混合")
        for source in sources {
            let original = mixed.items.first { $0.title == source.name }, link = mixed.items.first { $0.title == source.kind.title + " 引用" }
            for (label, item, shortcut) in [("original", original, false), ("reference", link, true)] {
                let expected = SessionListIcon.session(source.kind, shortcut: shortcut).menuImage()
                let row = item?.view as? SessionLinkBar.LinkButton
                checks["folderMenuIcon-" + label + "-" + source.kind.rawValue] = item?.image === expected && row?.image === expected && row!.bounds.height >= expected.size.height
            }
        }
        // Render the actual draggable menu rows for light/dark visual inspection.
        if let output = ProcessInfo.processInfo.environment["OSHELL_SESSION_LINKS_OUTPUT"] {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let preview = NSImage(size: NSSize(width: 440, height: CGFloat(mixed.items.count) * 32 + 16))
                NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                    preview.lockFocus(); NSColor.windowBackgroundColor.setFill(); NSRect(origin: .zero, size: preview.size).fill()
                    for (index, item) in mixed.items.enumerated() {
                        guard let row = item.view else { continue }
                        row.setFrameSize(NSSize(width: 420, height: 32))
                        NSGraphicsContext.saveGraphicsState()
                        let transform = NSAffineTransform(); transform.translateX(by: 10, yBy: preview.size.height - CGFloat(index + 1) * 32 - 8); transform.concat()
                        row.draw(row.bounds); NSGraphicsContext.restoreGraphicsState()
                    }
                    preview.unlockFocus()
                }
                if let tiff = preview.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: output).deletingPathExtension().appendingPathExtension(appearance.rawValue + ".png"))
                }
            }
        }
        let item = submenu(controller.quickMenu, ["Links"])?.items.first { $0.title == "根目录引用" }
        let tabCount = controller.tabs.count
        if let item, let action = item.action { _ = NSApp.sendAction(action, to: item.target, from: item) }
        checks["quickReferenceConnectsOriginalProfile"] = controller.tabs.count == tabCount + 1 && controller.selectedTab?.activePane.profile.id == sources[3].id
        checks["menuPresentationDoesNotRewriteConfiguration"] = savedData != nil && savedData == (try? Data(contentsOf: controller.store.url))

        // Verify mixed root folders, actual /Links sessions, and shortcut references:
        // 1) distinct bar icons between actual sessions and shortcut references,
        // 2) visible clearance between folder title rect and chevron rect (short & 220pt-capped),
        // 3) unified horizontal scroll bounds, and
        // 4) pointer-following drag preview origin for wide menu rows.
        let longFolder = "超长目录名称用于验证达到两百二十点宽度上限时标题截断与下拉箭头间距"
        var barSample = controller.configuration
        barSample.sessionLinks = SessionLinks()
        barSample.sessionLinks.folders = ["本地化中转目录", "运维", "sh", longFolder]
        var actualRootProfiles = [SessionProfile]()
        for (idx, source) in sources.enumerated() {
            var rootActual = source
            rootActual.id = UUID()
            rootActual.name = source.kind.title + " 实会"
            rootActual.group = SessionLinks.rootDirectory
            actualRootProfiles.append(rootActual)
            barSample.sessionLinks.add(profileID: source.id, name: source.kind.title + " 快捷\(idx)")
        }
        barSample.profiles = sources + actualRootProfiles
        barSample.sessionLinks.rootOrder = [
            SessionLinkItem.folder("本地化中转目录").key,
            SessionLinkItem.folder("运维").key,
            SessionLinkItem.session(actualRootProfiles[0].id).key,
            SessionLinkItem.link(barSample.sessionLinks.entries[0].id).key,
            SessionLinkItem.folder("sh").key,
            SessionLinkItem.link(barSample.sessionLinks.entries[1].id).key,
            SessionLinkItem.link(barSample.sessionLinks.entries[3].id).key,
            SessionLinkItem.folder(longFolder).key,
            SessionLinkItem.session(actualRootProfiles[1].id).key,
            SessionLinkItem.session(actualRootProfiles[2].id).key,
            SessionLinkItem.session(actualRootProfiles[3].id).key,
            SessionLinkItem.link(barSample.sessionLinks.entries[2].id).key
        ]
        _ = controller.saveConfiguration(barSample)
        controller.window?.setContentSize(NSSize(width: 1180, height: 620))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.sessionLinkBar.setScrollOffset(0)
        controller.sessionLinkBar.layoutSubtreeIfNeeded()
        let barButtons = controller.sessionLinkBar.buttons
        checks["mixedBarButtonsOrdered"] = barButtons.count == 12 && barButtons.first?.title == "本地化中转目录"

        func pngBytes(_ image: NSImage, appearance: NSAppearance.Name) -> Data? {
            let scale: CGFloat = 2, size = image.size
            guard let ctx = CGContext(data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.scaleBy(x: scale, y: scale)
            NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                image.draw(in: NSRect(origin: .zero, size: size))
                NSGraphicsContext.restoreGraphicsState()
            }
            return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        checks["barDistinguishesActualAndShortcutIcons"] = SessionKind.allCases.allSatisfy { kind in
            guard let actualBtn = barButtons.first(where: { btn in
                if case .session(let id) = btn.destination { return actualRootProfiles.first { $0.id == id }?.kind == kind }
                return false
            }), let linkBtn = barButtons.first(where: { btn in
                if case .link(let id) = btn.destination, let entry = barSample.sessionLinks.entries.first(where: { $0.id == id }) {
                    return sources.first { $0.id == entry.profileID }?.kind == kind
                }
                return false
            }) else { return false }
            guard actualBtn.iconStyle == .session(kind, shortcut: false),
                  linkBtn.iconStyle == .session(kind, shortcut: true) else { return false }
            return [false, true].allSatisfy { dark in
                let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
                let aData = pngBytes(actualBtn.iconStyle.image(dark: dark), appearance: appearance)
                let lData = pngBytes(linkBtn.iconStyle.image(dark: dark), appearance: appearance)
                return aData != nil && lData != nil && aData != lData
            }
        }

        let folderButtons = barButtons.filter { if case .folder = $0.destination { return true }; return false }
        checks["folderIncludesMaxWidthCappedSample"] = folderButtons.contains { $0.title == longFolder && $0.frame.width == 220 }
        checks["folderTitleAndChevronKeepVisibleGap"] = !folderButtons.isEmpty && folderButtons.allSatisfy { btn in
            let iconRect = btn.barIconSlotRect(in: btn.bounds)
            let titleRect = btn.barTitleRect(in: btn.bounds)
            let naturalWidth = ceil((btn.title as NSString).size(withAttributes: [.font: btn.font!]).width)
            guard let chevronRect = btn.barChevronRect(in: btn.bounds) else { return false }
            return titleRect.minX - iconRect.maxX >= 3
                && titleRect.width >= min(16, naturalWidth)
                && chevronRect.minX - titleRect.maxX >= 4
                && btn.bounds.maxX - chevronRect.maxX >= 5
        }

        let rightOrigin = SessionLinkBar.dragPreviewOrigin(
            in: NSRect(x: 0, y: 0, width: 180, height: 28),
            previewSize: NSSize(width: 80, height: 26),
            pointer: NSPoint(x: 155, y: 14),
            fromMenu: true
        )
        let centerOrigin = SessionLinkBar.dragPreviewOrigin(
            in: NSRect(x: 0, y: 0, width: 240, height: 28),
            previewSize: NSSize(width: 80, height: 26),
            pointer: NSPoint(x: 120, y: 14),
            fromMenu: true
        )
        let barOrigin = SessionLinkBar.dragPreviewOrigin(
            in: NSRect(x: 0, y: 0, width: 120, height: 26),
            previewSize: NSSize(width: 120, height: 26),
            pointer: NSPoint(x: 95, y: 13),
            fromMenu: false
        )
        checks["menuDragPreviewFollowsPointer"] = rightOrigin.x == 100
            && (rightOrigin.x...(rightOrigin.x + 80)).contains(155)
            && centerOrigin.x == 80
            && barOrigin == .zero

        // Exact-fit scroll boundary check: when one button and the scroll viewport share the exact same width,
        // neither wheel scrolling, drag edge auto-scroll, nor layout may shift the scroll origin away from 0.
        let standalone = SessionLinkBar(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        standalone.update([.init(target: .link(UUID()), title: "fedora", detail: "ssh", kind: .ssh)], menu: NSMenu())
        standalone.layoutSubtreeIfNeeded()
        let singleWidth = standalone.buttons[0].frame.width
        standalone.setFrameSize(NSSize(width: singleWidth + 74, height: 30))
        standalone.layoutSubtreeIfNeeded()
        if let singleScroll = standalone.subviews.compactMap({ $0 as? NSScrollView }).first {
            let wheelCG = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -32, wheel3: 0)
            if let wheel = wheelCG.flatMap(NSEvent.init(cgEvent:)) { singleScroll.scrollWheel(with: wheel) }
            let afterWheel = singleScroll.contentView.bounds.minX
            let edgeDrag = SessionLinkDragFixture()
            edgeDrag.draggingSource = standalone.buttons[0]
            edgeDrag.draggingPasteboard.setString(standalone.buttons[0].destination.key, forType: SessionLinkBar.pasteboardType)
            edgeDrag.draggingLocation = standalone.convert(NSPoint(x: singleScroll.frame.maxX - 4, y: 15), to: nil)
            _ = standalone.updateDrop(edgeDrag)
            let afterAutoScroll = singleScroll.contentView.bounds.minX
            standalone.needsLayout = true; standalone.layoutSubtreeIfNeeded()
            checks["exactFitCannotOverScroll"] = singleScroll.contentSize.width == singleWidth
                && standalone.maxScrollOffset == 0
                && afterWheel == 0
                && afterAutoScroll == 0
                && singleScroll.contentView.bounds.minX == 0
        } else {
            checks["exactFitCannotOverScroll"] = false
        }

        // Verify single-click switching between open folder menus and clearing hover on the previous folder.
        if let win = controller.window,
           let firstFolder = controller.sessionLinkBar.buttons.first(where: { $0.title == "本地化中转目录" }),
           let secondFolder = controller.sessionLinkBar.buttons.first(where: { $0.title == "运维" }) {
            win.makeKeyAndOrderFront(nil)
            firstFolder.setHovered(true)
            var hoverMovedToSecond = false
            var firstClearedOnSwitch = false
            var secondStayedOpenAfterMouseUp = false
            var stage = 0
            var postUpTicks = 0
            let secondCenterInWin = secondFolder.convert(NSPoint(x: secondFolder.bounds.midX, y: secondFolder.bounds.midY), to: nil)

            let driver = Timer(timeInterval: 0.025, repeats: true) { timer in
                switch stage {
                case 0:
                    guard SessionLinkBar.activeFolderPopup?.button === firstFolder else { return }
                    stage = 1
                    if let move = NSEvent.mouseEvent(with: .mouseMoved, location: secondCenterInWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                        // Read the simulated hover before AppKit can coalesce a
                        // real pointer movement into this menu's tracking loop.
                        SessionLinkBar.handleMenuTrackingEvent(move)
                        hoverMovedToSecond = !firstFolder.isBarHovered && secondFolder.isBarHovered && firstFolder.isBarMenuOpen
                    }
                case 1:
                    stage = 2
                    if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: secondCenterInWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1) {
                        NSApp.postEvent(down, atStart: false)
                    }
                case 2:
                    guard SessionLinkBar.activeFolderPopup?.button === secondFolder else { return }
                    firstClearedOnSwitch = !firstFolder.isBarMenuOpen && !firstFolder.isBarHovered && secondFolder.isBarMenuOpen
                    stage = 3
                    if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: secondCenterInWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
                        NSApp.postEvent(up, atStart: false)
                    }
                default:
                    postUpTicks += 1
                    guard postUpTicks >= 2 else { return }
                    secondStayedOpenAfterMouseUp = SessionLinkBar.activeFolderPopup?.button === secondFolder
                        && secondFolder.isBarMenuOpen
                        && !firstFolder.isBarMenuOpen
                        && !firstFolder.isBarHovered
                    timer.invalidate()
                    SessionLinkBar.activeFolderPopup?.menu?.cancelTrackingWithoutAnimation()
                }
            }
            let watchdog = Timer(timeInterval: 2.0, repeats: false) { _ in
                driver.invalidate()
                SessionLinkBar.activeFolderPopup?.menu?.cancelTrackingWithoutAnimation()
            }
            for timer in [driver, watchdog] {
                RunLoop.main.add(timer, forMode: .eventTracking)
                RunLoop.main.add(timer, forMode: .default)
            }
            firstFolder.clicked?()
            driver.invalidate(); watchdog.invalidate()
            checks["folderMenuHoverMovesAcrossBar"] = hoverMovedToSecond
            checks["folderMenuSingleClickSwitchesAndClearsPrevious"] = firstClearedOnSwitch
                && secondStayedOpenAfterMouseUp
                && !firstFolder.isBarMenuOpen
                && !secondFolder.isBarMenuOpen
        } else {
            checks["folderMenuHoverMovesAcrossBar"] = false
            checks["folderMenuSingleClickSwitchesAndClearsPrevious"] = false
        }

        // Regression 1: Pressing mouseDown (without mouseUp) on a non-folder link while a folder menu is open
        // must never prematurely connect the session before mouseUp / drag threshold evaluation.
        if let win = controller.window,
           let firstFolder = controller.sessionLinkBar.buttons.first(where: { $0.title == "本地化中转目录" }),
           let linkButton = controller.sessionLinkBar.buttons.first(where: { if case .link = $0.destination { return true }; return false }) {
            let tabsBefore = controller.tabs.count
            let linkCenterInWin = linkButton.convert(NSPoint(x: linkButton.bounds.midX, y: linkButton.bounds.midY), to: nil)
            var sentDown = false
            var stage = 0
            let driver = Timer(timeInterval: 0.025, repeats: true) { timer in
                switch stage {
                case 0:
                    guard SessionLinkBar.activeFolderPopup?.button === firstFolder else { return }
                    stage = 1
                    sentDown = true
                    if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: linkCenterInWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1) {
                        NSApp.postEvent(down, atStart: false)
                    }
                default:
                    timer.invalidate()
                    SessionLinkBar.activeFolderPopup?.menu?.cancelTrackingWithoutAnimation()
                }
            }
            let watchdog = Timer(timeInterval: 2.0, repeats: false) { _ in
                driver.invalidate()
                SessionLinkBar.activeFolderPopup?.menu?.cancelTrackingWithoutAnimation()
            }
            for timer in [driver, watchdog] {
                RunLoop.main.add(timer, forMode: .eventTracking)
                RunLoop.main.add(timer, forMode: .default)
            }
            firstFolder.clicked?()
            driver.invalidate(); watchdog.invalidate()
            checks["linkMouseDownDuringOpenFolderDoesNotConnect"] = sentDown
                && controller.tabs.count == tabsBefore
                && !firstFolder.isBarMenuOpen
        } else {
            checks["linkMouseDownDuringOpenFolderDoesNotConnect"] = false
        }

        // Regression 2: Clicking or hovering a foreground panel covering the link bar while a folder menu is open
        // must never switch folders, hover, or activate links behind the panel.
        for child in [false, true] {
            let check = child ? "sameLevelChildPanelBlocksBarHit" : "occludingForegroundPanelBlocksBarHit"
            guard let win = controller.window,
                  let firstFolder = controller.sessionLinkBar.buttons.first(where: { $0.title == "本地化中转目录" }),
                  let secondFolder = controller.sessionLinkBar.buttons.first(where: { $0.title == "运维" }),
                  let linkButton = controller.sessionLinkBar.buttons.first(where: { if case .link = $0.destination { return true }; return false }) else {
                checks[check] = false; continue
            }
            let tabsBefore = controller.tabs.count
            let secondCenterInWin = secondFolder.convert(NSPoint(x: secondFolder.bounds.midX, y: secondFolder.bounds.midY), to: nil)
            let linkCenterInWin = linkButton.convert(NSPoint(x: linkButton.bounds.midX, y: linkButton.bounds.midY), to: nil)
            let secondScreen = win.convertPoint(toScreen: secondCenterInWin)
            let linkScreen = win.convertPoint(toScreen: linkCenterInWin)
            let minX = min(secondScreen.x, linkScreen.x) - 60
            let maxX = max(secondScreen.x, linkScreen.x) + 60
            let panel = NSPanel(contentRect: NSRect(x: minX, y: secondScreen.y - 40, width: maxX - minX, height: 90), styleMask: child ? [.borderless, .nonactivatingPanel] : [.titled, .utilityWindow], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            if child {
                panel.level = win.level
                win.addChildWindow(panel, ordered: .above)
            } else { panel.level = .floating }
            panel.orderFront(nil)
            let secondInPanel = panel.convertPoint(fromScreen: secondScreen)
            let linkInPanel = panel.convertPoint(fromScreen: linkScreen)
            var hoverBlockedWhileOpen = false
            var coversFolder = false
            var postedPanelClicks = false
            var switchedDuringPanelClicks = false
            var stage = 0
            let driver = Timer(timeInterval: 0.025, repeats: true) { timer in
                switch stage {
                case 0:
                    guard SessionLinkBar.activeFolderPopup?.button === firstFolder else { return }
                    stage = 1
                    coversFolder = panel.isVisible && panel.frame.contains(secondScreen)
                        && (!child || (panel.parent === win && panel.level == win.level))
                    secondFolder.setHovered(true)
                    if let move = NSEvent.mouseEvent(with: .mouseMoved, location: secondInPanel, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                        SessionLinkBar.handleMenuTrackingEvent(move)
                    }
                    hoverBlockedWhileOpen = !secondFolder.isBarHovered && !linkButton.isBarHovered
                case 1:
                    postedPanelClicks = true
                    stage = 2
                    for (loc, winNum, evNum) in [(secondInPanel, panel.windowNumber, 4), (linkInPanel, panel.windowNumber, 5), (secondCenterInWin, win.windowNumber, 6)] {
                        if let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: winNum, context: nil, eventNumber: evNum, clickCount: 1, pressure: 1) {
                            SessionLinkBar.handleMenuTrackingEvent(ev)
                        }
                    }
                default:
                    if SessionLinkBar.activeFolderPopup?.button === secondFolder {
                        switchedDuringPanelClicks = true
                    }
                    timer.invalidate()
                    SessionLinkBar.activeFolderPopup?.menu?.cancelTrackingWithoutAnimation()
                }
            }
            let watchdog = Timer(timeInterval: 2.0, repeats: false) { _ in
                driver.invalidate()
                SessionLinkBar.activeFolderPopup?.menu?.cancelTrackingWithoutAnimation()
            }
            for timer in [driver, watchdog] {
                RunLoop.main.add(timer, forMode: .eventTracking)
                RunLoop.main.add(timer, forMode: .default)
            }
            firstFolder.clicked?()
            driver.invalidate(); watchdog.invalidate()
            if child { win.removeChildWindow(panel) }
            panel.close()
            checks[check] = hoverBlockedWhileOpen
                && coversFolder
                && postedPanelClicks
                && !switchedDuringPanelClicks
                && !secondFolder.isBarMenuOpen
                && controller.tabs.count == tabsBefore
            if checks[check] != true {
                print("\(check): covers=\(coversFolder), hoverBlocked=\(hoverBlockedWhileOpen), clicks=\(postedPanelClicks), switched=\(switchedDuringPanelClicks)")
            }
        }

        if let output = ProcessInfo.processInfo.environment["OSHELL_SESSION_LINKS_OUTPUT"], let win = controller.window {
            let barView = controller.sessionLinkBar
            barView.wantsLayer = true
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                PopupPresentation.applyAppearance(NSAppearance(named: appearance), to: win)
                win.contentView?.layoutSubtreeIfNeeded(); barView.layoutSubtreeIfNeeded(); win.display(); CATransaction.flush()
                let scale: CGFloat = 2, size = barView.bounds.size
                if let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    context.scaleBy(x: scale, y: scale)
                    barView.effectiveAppearance.performAsCurrentDrawingAppearance {
                        context.setFillColor(NSColor.windowBackgroundColor.cgColor); context.fill(barView.bounds)
                        barView.layer?.render(in: context)
                    }
                    if let cgImage = context.makeImage(), let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: output).deletingPathExtension().appendingPathExtension("bar-" + appearance.rawValue + ".png"))
                    }
                }
            }
        }
    }
}
