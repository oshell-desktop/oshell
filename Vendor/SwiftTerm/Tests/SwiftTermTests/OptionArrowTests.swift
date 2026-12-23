// SPDX-License-Identifier: GPL-3.0-only
#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftTerm
import Testing

@MainActor
struct OptionArrowTests {
    private final class RecordingTerminal: LocalProcessTerminalView {
        var writes: [[UInt8]] = []

        override func send(source: TerminalView, data: ArraySlice<UInt8>) {
            writes.append(Array(data))
        }

        func press(_ key: Int, flags: NSEvent.ModifierFlags = .option, repeating: Bool = false) throws -> [[UInt8]] {
            let arrow = key == kVK_LeftArrow ? "\u{f702}" : "\u{f703}"
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags.union([.function, .numericPad]),
                timestamp: 0, windowNumber: 0, context: nil, characters: arrow,
                charactersIgnoringModifiers: arrow, isARepeat: repeating, keyCode: UInt16(key)))
            writes.removeAll()
            keyDown(with: event)
            return writes
        }
    }

    @Test func optionArrowsSendOneWordMotionPerPress() throws {
        let view = RecordingTerminal(frame: CGRect(x: 0, y: 0, width: 640, height: 320))
        for applicationCursor in [false, true] {
            view.getTerminal().applicationCursor = applicationCursor
            #expect(try view.press(kVK_LeftArrow) == [[0x1b, 0x62]])
            #expect(try view.press(kVK_RightArrow) == [[0x1b, 0x66]])
            #expect(try view.press(kVK_LeftArrow, flags: [.option, .capsLock], repeating: true) == [[0x1b, 0x62]])
            #expect(try view.press(kVK_RightArrow, repeating: true) == [[0x1b, 0x66]])
        }
    }

    @Test func vimWordMotionAndReturnToShell() throws {
        let view = RecordingTerminal(frame: CGRect(x: 0, y: 0, width: 640, height: 320))
        // Vim enters application cursor and keypad modes even when t_ti is empty.
        let alternate = "\u{1b}[?1049h"
        let modifiedKeys = "\u{1b}[>4;2m"
        for start in [alternate + modifiedKeys, modifiedKeys, alternate] {
            view.feed(text: start + "\u{1b}[?1h\u{1b}=")
            #expect(try view.press(kVK_LeftArrow) == [Array("\u{1b}[1;5D".utf8)])
            #expect(try view.press(kVK_RightArrow) == [Array("\u{1b}[1;5C".utf8)])
            #expect(try view.press(kVK_RightArrow, repeating: true) == [Array("\u{1b}[1;5C".utf8)])
            #expect(try view.press(kVK_RightArrow, flags: []) == [Array("\u{1b}OC".utf8)])
            view.feed(text: "\u{1b}[>4;m\u{1b}[?1l\u{1b}>")
            if start.hasPrefix(alternate) { view.feed(text: "\u{1b}[?1049l") }
            // Zsh can enable application keys at the next shell prompt.
            view.feed(text: "\u{1b}[?1h\u{1b}=")
            #expect(try view.press(kVK_LeftArrow) == [[0x1b, 0x62]])
            #expect(try view.press(kVK_RightArrow) == [[0x1b, 0x66]])
            view.feed(text: "\u{1b}[?1l\u{1b}>")
        }
    }

    @Test func preserveNavigationAndApplicationKeySequences() throws {
        let view = RecordingTerminal(frame: CGRect(x: 0, y: 0, width: 640, height: 320))
        #expect(try view.press(kVK_LeftArrow, flags: []) == [Array("\u{1b}[D".utf8)])
        #expect(try view.press(kVK_RightArrow, flags: .control) == [Array("\u{1b}[1;5C".utf8)])
        #expect(try view.press(kVK_LeftArrow, flags: [.option, .shift]) == [Array("\u{1b}[1;4D".utf8)])
        view.feed(text: "\u{1b}[?1049h")
        #expect(try view.press(kVK_LeftArrow) == [Array("\u{1b}[1;3D".utf8)])
        view.feed(text: "\u{1b}[?1049l\u{1b}[>3u")
        #expect(try view.press(kVK_RightArrow, repeating: true) == [Array("\u{1b}[1;3:2C".utf8)])
        view.feed(text: "\u{1b}[<u")
        #expect(try view.press(kVK_RightArrow) == [[0x1b, 0x66]])
    }
}
#endif
