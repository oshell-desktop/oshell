// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors
import AppKit
import OShellCore
import SwiftTerm

// The desktop may belong to another application during automation. Control
// only this external input; the responder chain and pasteboard are real.
private final class ProgramCopyTestWindow: NSWindow {
    var reportsKey = true
    override var isKeyWindow: Bool { reportsKey }
}

enum CommandInputTest {
    static func run(_ workspace: WorkspaceController) {
        let timer = Timer(timeInterval: 0.2, repeats: false) { _ in exercise(workspace) }
        RunLoop.main.add(timer, forMode: .common)
    }
    private static func exercise(_ workspace: WorkspaceController) {
        var checks = [String: Bool]()
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let ascii = "curl --url 'https://example.test/path' -H \"accept: */*\"; echo a...b -- --help"
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func later(_ body: @escaping () -> Void) {
            let timer = Timer(timeInterval: 0.15, repeats: false) { _ in body() }
            RunLoop.main.add(timer, forMode: .common); RunLoop.main.add(timer, forMode: .modalPanel)
        }
        func verifyLiteral(_ view: NSTextView, _ label: String) {
            view.isAutomaticQuoteSubstitutionEnabled = true
            view.isAutomaticDashSubstitutionEnabled = true
            view.isAutomaticTextReplacementEnabled = true
            view.isAutomaticSpellingCorrectionEnabled = true
            view.smartInsertDeleteEnabled = true
            checks[label + "SubstitutionsStayDisabled"] = !view.isAutomaticQuoteSubstitutionEnabled && !view.isAutomaticDashSubstitutionEnabled && !view.isAutomaticTextReplacementEnabled && !view.isAutomaticSpellingCorrectionEnabled && !view.smartInsertDeleteEnabled && view.enabledTextCheckingTypes == 0
            view.string = ""; view.setSelectedRange(NSRange(location: 0, length: 0))
            for character in ascii { view.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            view.checkTextInDocument(nil)
            checks[label + "ASCIIRetained"] = view.string == ascii
        }
        workspace.newBlankTab()
        let initial = "curl --url 'https://example.test/' \\\n  -H 'accept: text/html'\n中文文件：Ａ.txt"
        let unicode = "\n中文，标点 ＡＢＣ１２３ ‘原样’"
        later {
            guard let window = NSApp.modalWindow, let root = window.contentView,
                  let editor = descendants(root).compactMap({ $0 as? CommandTextView }).first else { checks["previewEditor"] = false; NSApp.abortModal(); return }
            checks["previewEditor"] = true
            checks["previewHasTextLayout"] = editor.textStorage != nil && editor.textContainer != nil && editor.frame.width > 100
            checks["previewDoesNotRewriteClipboard"] = editor.string == initial
            checks["previewInitiallyFocused"] = window.firstResponder === editor
            verifyLiteral(editor, "preview")
            editor.insertText("\n", replacementRange: NSRange(location: NSNotFound, length: 0))
            editor.setMarkedText("zhongwen", selectedRange: NSRange(location: 8, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            checks["chineseCompositionSupported"] = editor.hasMarkedText()
            editor.insertText("中文，标点", replacementRange: NSRange(location: NSNotFound, length: 0))
            checks["chineseCompositionCommits"] = !editor.hasMarkedText() && editor.string == ascii + "\n中文，标点"
            editor.insertText(" ＡＢＣ１２３ ‘原样’", replacementRange: NSRange(location: NSNotFound, length: 0))
            later {
                checks["delayedCheckingDoesNotRewrite"] = editor.string == ascii + unicode
                descendants(root).compactMap { $0 as? NSButton }.first { $0.title == "粘贴" }?.performClick(nil)
            }
        }
        let accepted = InputDialogs.previewPaste(initial, destinations: "隔离测试")
        checks["confirmedTextIsExact"] = accepted?.text == ascii + unicode
        checks["previewOptOutDefaultsOff"] = accepted?.disableFuturePreview == false
        later { if let window = NSApp.modalWindow { _ = PopupKeyboard.dismiss(window: window) } }
        checks["cancelDoesNotReturnText"] = InputDialogs.previewPaste(initial, destinations: "隔离测试") == nil
        if let pane = workspace.selectedTab?.activePane {
            func previewAction(confirm: Bool) {
                later {
                    guard let root = NSApp.modalWindow?.contentView else { checks["previewShown"] = false; return }
                    let views = descendants(root)
                    let checkbox = views.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "paste.disablePreview" }
                    checks["previewCheckboxExists"] = checkbox != nil
                    if let checkbox, let editor = views.compactMap({ $0 as? CommandTextView }).first {
                        let boxRect = checkbox.convert(checkbox.bounds, to: root)
                        let editorRect = editor.enclosingScrollView!.convert(editor.enclosingScrollView!.bounds, to: root)
                        checks["previewCheckboxBelowEditor"] = boxRect.maxY <= editorRect.minY
                        checkbox.state = .on
                    }
                    views.compactMap { $0 as? NSButton }.first { $0.title == (confirm ? "粘贴" : "取消") }?.performClick(nil)
                }
            }
            previewAction(confirm: false)
            workspace.pasteText(" \n ", from: pane)
            checks["cancelOptOutKeepsPreference"] = workspace.configuration.preferences.confirmMultilinePaste
            previewAction(confirm: true)
            workspace.pasteText(" \n ", from: pane)
            checks["optOutPersists"] = !workspace.configuration.preferences.confirmMultilinePaste && (try? workspace.store.load().preferences.confirmMultilinePaste) == false
            later {
                if let window = NSApp.modalWindow { checks["optOutSkipsNextPreview"] = false; _ = PopupKeyboard.dismiss(window: window) }
            }
            checks["optOutSkipsNextPreview"] = true
            workspace.pasteText(" \n ", from: pane)
            // Let the optional modal watchdog finish before opening settings.
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            later {
                guard let root = NSApp.modalWindow?.contentView else { checks["settingsShown"] = false; return }
                root.layoutSubtreeIfNeeded()
                let views = descendants(root), buttons = views.compactMap { $0 as? NSButton }
                let preview = buttons.first { $0.identifier?.rawValue == "settings.paste.preview" }
                checks["settingsReflectsOptOut"] = preview?.state == .off
                preview?.state = .on
                let tabs = views.compactMap { $0 as? NSTabView }.first
                tabs?.selectTabViewItem(withIdentifier: "selection"); root.layoutSubtreeIfNeeded()
                let selectionButtons = descendants(root).compactMap { $0 as? NSButton }
                let programCopy = selectionButtons.first { $0.identifier?.rawValue == "settings.selection.programCopy" }
                checks["programCopyDirectDefaultsOff"] = programCopy?.state == .off
                programCopy?.state = .on
                for id in ["settings.copy.trimLeading", "settings.copy.trimTrailing"] {
                    let button = selectionButtons.first { $0.identifier?.rawValue == id }
                    checks[id + ".defaultOff"] = button?.state == .off
                    button?.state = .on
                }
                if let page = descendants(root).first(where: { $0 is TerminalSelectionSettingsView }) {
                    checks["copySettingsFitPage"] = descendants(page).filter { $0 is NSButton || $0 is NSTextField }.allSatisfy { page.bounds.contains($0.convert($0.bounds, to: page)) }
                }
                buttons.first { $0.title == "应用" }?.performClick(nil)
            }
            workspace.showPreferences()
            checks["settingsCanReenablePreview"] = workspace.configuration.preferences.confirmMultilinePaste && (try? workspace.store.load().preferences.confirmMultilinePaste) == true
            checks["copyOptionsSaved"] = (try? workspace.store.load().preferences.copyTrimLeadingWhitespace) == true && (try? workspace.store.load().preferences.copyTrimTrailingWhitespace) == true
            let terminal = pane.terminal
            terminal.copyPasteboard = clipboard
            terminal.feed(text: "\u{1b}c  alpha  beta   ")
            terminal.selection.setSelection(start: Position(col: 0, row: 0), end: Position(col: 15, row: 0))
            terminal.copy(terminal)
            checks["manualCopyUsesLiveSettings"] = clipboard.string(forType: .string) == "alpha  beta"
            terminal.selectAll(nil)
            checks["autoCopyUsesLiveSettings"] = clipboard.string(forType: .string) == "alpha  beta"
            terminal.feed(text: "\u{1b}c   ")
            terminal.selectAll(nil)
            terminal.copy(terminal)
            checks["allWhitespaceDoesNotKeepStaleClipboard"] = clipboard.string(forType: .string) == ""
        }
        workspace.toggleComposer()
        checks["composerUsesLiteralEditor"] = workspace.composer.editor is CommandTextView
        verifyLiteral(workspace.composer.editor, "composer")
        workspace.window?.makeKeyAndOrderFront(nil); workspace.window?.makeFirstResponder(workspace.quickSendBar.field)
        if let editor = workspace.quickSendBar.field.currentEditor() as? NSTextView {
            checks["quickSendUsesLiteralEditor"] = editor is CommandTextView
            verifyLiteral(editor, "quickSend")
        } else { checks["quickSendUsesLiteralEditor"] = false }
        checks["typingDoesNotSendCommands"] = workspace.quickSendBar.history.isEmpty && workspace.selectedTab?.activePane.isBlank == true
        checks.merge(programCopyChecks(workspace.configuration.preferences, clipboard)) { _, new in new }
        let report: [String: Any] = ["passed":checks.values.allSatisfy { $0 }, "checks":checks]
        if let output = ProcessInfo.processInfo.environment["OSHELL_COMMAND_INPUT_OUTPUT"] { try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: output)) }
        print("Command input checks: \(checks.count); failures: \(checks.filter { !$0.value }.keys.sorted())")
        workspace.shutdown(); NSApp.terminate(nil)
    }

    private static func programCopyChecks(_ preferences: Preferences, _ board: NSPasteboard) -> [String: Bool] {
        let window = ProgramCopyTestWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 280), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let pane = TerminalPane(profile: .local, preferences: preferences)
        let other = TerminalPane(profile: .local, preferences: preferences)
        let split = NSSplitView(frame: window.contentRect(forFrameRect: window.frame))
        split.isVertical = true
        split.addArrangedSubview(pane.view); split.addArrangedSubview(other.view)
        window.contentView = split
        window.orderFront(nil)
        defer { pane.shutdown(); other.shutdown(); window.close() }
        let terminal = pane.terminal
        terminal.copyPasteboard = board
        other.terminal.copyPasteboard = board
        pane.activate()
        var checks = ["programCopyFocusedTerminal": window.firstResponder === terminal]
        func frame(_ text: String) -> Data {
            Data(("\u{1b}]52;c;" + Data(text.utf8).base64EncodedString() + "\u{1b}\\").utf8)
        }
        func acrossReads(_ outputs: [Data], check: (_ send: (Int) -> Void) -> Bool) -> Bool {
            let length = outputs.reduce(0) { $0 + $1.count }
            let model = terminal.getTerminal()
            var reference: (Data, Int, Int)?
            for split in -1...length {
                var offset = 0
                let passed = check { index in
                    let bytes = outputs[index]
                    if split == -1 { for byte in bytes { pane.receive(Data([byte])) } }
                    else if split > offset && split < offset + bytes.count {
                        pane.receive(bytes.prefix(split - offset)); pane.receive(bytes.dropFirst(split - offset))
                    } else { pane.receive(bytes) }
                    offset += bytes.count
                }
                let cursor = model.getCursorLocation()
                let screen = (model.getBufferAsData(), cursor.x, cursor.y)
                if !passed || offset != length { return false }
                if let reference, reference != screen { return false }
                reference = screen
            }
            return true
        }
        func mouse(_ type: NSEvent.EventType, clicks: Int = 1, age: TimeInterval = 0) {
            let column: CGFloat = type == .leftMouseDown ? 2 : 7
            let point = terminal.convert(NSPoint(x: column * 8, y: terminal.bounds.maxY - 8), to: nil)
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime - age, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
            switch type {
            case .leftMouseDown: terminal.mouseDown(with: event)
            case .leftMouseDragged: terminal.mouseDragged(with: event)
            default: terminal.mouseUp(with: event)
            }
        }
        let copyItem = NSMenuItem(title: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        var settings = TerminalSelectionSettings.load()
        pane.receive(frame("keyboard copy"))
        checks["explicitProgramCopySettingApplies"] = settings.allowProgramCopy && board.string(forType: .string) == "keyboard copy" && window.attachedSheet == nil
        let directChange = board.changeCount
        other.receive(frame("unfocused"))
        window.reportsKey = false
        pane.receive(frame("background window"))
        window.reportsKey = true
        checks["directCopyRequiresFocusedForegroundPane"] = board.changeCount == directChange
        settings.allowProgramCopy = false
        settings.save()
        checks["leavingAlternateScreenInvalidatesProgramCopy"] = acrossReads([
            Data("\u{1b}[?1049h".utf8), frame("alternate screen selection"), Data("\u{1b}[?1049l".utf8)
        ]) { send in
            send(0); send(1)
            let cached = terminal.validateUserInterfaceItem(copyItem), before = board.changeCount
            send(2); terminal.copy(terminal)
            return cached && !terminal.validateUserInterfaceItem(copyItem) && board.changeCount == before
        }
        terminal.feed(text: "\u{1b}[?1002h\u{1b}[?1006h")
        let sample = "  选中的文本 👋\nsecond line  "
        board.clearContents()
        board.setString("original", forType: .string)
        mouse(.leftMouseDown); mouse(.leftMouseDragged); mouse(.leftMouseUp)
        let first = frame(sample)
        pane.receive(first.prefix(9))
        pane.receive(first.dropFirst(9))
        checks["dragCopiesFirstReplyWithoutPrompt"] = board.string(forType: .string) == sample && window.attachedSheet == nil
        pane.receive(frame("second request"))
        checks["dragAllowsOnlyOneLaterWrite"] = board.string(forType: .string) == sample
        mouse(.leftMouseDown); mouse(.leftMouseDragged)
        pane.receive(frame("early selection"))
        checks["dragWaitsUntilMouseUp"] = board.string(forType: .string) == sample
        mouse(.leftMouseUp)
        checks["mouseUpCopiesEarlySelection"] = board.string(forType: .string) == "early selection"
        pane.receive(frame("final selection"))
        checks["releaseCanRefineSelection"] = board.string(forType: .string) == "final selection"
        mouse(.leftMouseDown, clicks: 2); mouse(.leftMouseUp, clicks: 2)
        pane.receive(Data("\u{1b}]52;;c2Vjb25k\u{7}".utf8))
        checks["doubleClickCopiesSelection"] = board.string(forType: .string) == "second"
        mouse(.leftMouseDown); mouse(.leftMouseUp)
        pane.receive(frame("manual"))
        checks["plainClickDoesNotAuthorizeCopy"] = board.string(forType: .string) == "second" && window.attachedSheet == nil
        checks["menuEnablesManualProgramCopy"] = terminal.validateUserInterfaceItem(copyItem)
        _ = NSApp.sendAction(copyItem.action!, to: terminal, from: copyItem)
        checks["manualCopyUsesProgramSelection"] = board.string(forType: .string) == "manual"
        mouse(.leftMouseDown, age: 8); mouse(.leftMouseDragged, age: 7); mouse(.leftMouseUp, age: 6)
        pane.receive(frame("late"))
        checks["expiredGestureDoesNotWrite"] = board.string(forType: .string) == "manual"
        terminal.copy(terminal)
        checks["delayedSelectionAllowsManualCopy"] = board.string(forType: .string) == "late"
        checks["twoCompletedDragsCopyBothRepliesInOrder"] = acrossReads([
            frame("selection A"), frame("selection B"), frame("unrequested third reply")
        ]) { send in
            for _ in 0..<2 { mouse(.leftMouseDown); mouse(.leftMouseDragged); mouse(.leftMouseUp) }
            send(0)
            let copiedFirst = board.string(forType: .string) == "selection A"
            send(1)
            let afterBothReplies = board.changeCount
            send(2)
            return copiedFirst && board.string(forType: .string) == "selection B" && board.changeCount == afterBothReplies
        }
        var manualPreferences = preferences
        manualPreferences.copyOnSelect = false; pane.apply(manualPreferences)
        mouse(.leftMouseDown); mouse(.leftMouseDragged); mouse(.leftMouseUp)
        pane.receive(frame("manual only"))
        checks["autoCopyOffWaitsForManualCopy"] = board.string(forType: .string) == "selection B"
        terminal.copy(terminal)
        checks["autoCopyOffKeepsManualCopy"] = board.string(forType: .string) == "manual only"
        pane.apply(preferences)
        mouse(.leftMouseDown); mouse(.leftMouseDragged); mouse(.leftMouseUp)
        let change = board.changeCount
        pane.receive(Data("\u{1b}]52;c;!\u{7}\u{1b}]52;c;/w==\u{7}\u{1b}]52;c;\u{7}\u{1b}]52;c;?\u{7}".utf8))
        terminal.copy(terminal)
        checks["emptySelectionAndInvalidRequestsPreserveClipboard"] = board.changeCount == change
        checks["programCannotReadClipboard"] = terminal.clipboardRead(source: terminal) == nil
        window.reportsKey = false
        pane.receive(frame("background window"))
        checks["backgroundWindowCannotReplaceClipboard"] = board.changeCount == change && window.attachedSheet == nil
        window.reportsKey = true
        other.activate()
        checks["programCopyFocusedSecondTerminal"] = window.firstResponder === other.terminal
        pane.receive(frame("background"))
        checks["backgroundPaneCannotReplaceClipboard"] = board.changeCount == change && window.attachedSheet == nil
        other.receive(frame("independent pane"))
        checks["newPaneCannotUsePreviousGesture"] = board.changeCount == change && window.attachedSheet == nil
        pane.activate()
        pane.receive(frame("focus returned"))
        checks["focusChangeCancelsPendingGesture"] = board.changeCount == change
        return checks
    }
}
