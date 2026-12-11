// SPDX-License-Identifier: GPL-3.0-only
import SwiftTerm
import Testing

struct InlineShellPromptTests {
    private enum Event {
        case output(String), beginInput
    }

    private struct Screen: Equatable {
        let lines: [String]
        let x, y: Int
    }

    // A user input boundary must stay in the same place even when the surrounding
    // PTY output arrives in different reads.
    private func exercise(_ events: [Event], cols: Int, rows: Int = 5, enabled: Bool = true) -> Screen {
        let length = events.reduce(0) { total, event in
            if case .output(let text) = event { return total + text.utf8.count }
            return total
        }
        func run(split: Int?, bytewise: Bool = false) -> Screen {
            let host = HeadlessTerminal(options: TerminalOptions(cols: cols, rows: rows)) { _ in }
            let terminal = host.terminal!
            var offset = 0
            for event in events {
                switch event {
                case .beginInput:
                    if enabled { terminal.beginShellInput(on: terminal.getCursorLineText(), recognizedPrompt: true) }
                case .output(let text):
                    let bytes = Array(text.utf8)
                    if bytewise {
                        for byte in bytes { terminal.feed(buffer: [byte][...]) }
                    } else if let split, split > offset, split < offset + bytes.count {
                        terminal.feed(buffer: bytes.prefix(split - offset))
                        terminal.feed(buffer: bytes.dropFirst(split - offset))
                    } else { terminal.feed(buffer: bytes[...]) }
                    offset += bytes.count
                }
            }
            let cursor = terminal.getCursorLocation()
            return Screen(lines: (0..<rows).map { terminal.getLine(row: $0)!.translateToString(trimRight: true) },
                          x: cursor.x, y: cursor.y)
        }
        let whole = run(split: nil)
        #expect(run(split: nil, bytewise: true) == whole)
        for split in 0...length { #expect(run(split: split) == whole, "split at byte \(split)") }
        return whole
    }

    @Test func editingWrappedCommandKeepsNativeCursor() {
        let prompt = "u@h:~$ "
        let events: [Event] = [.output(prompt), .beginInput,
            .output("printf 0\r\n" + String(repeating: "0", count: 22) + prompt), .beginInput,
            .output("echo hello\r" + prompt + "\u{1b}[1@X")]
        let screen = exercise(events, cols: 32)
        #expect(screen == exercise(events, cols: 32, enabled: false))
        #expect(screen.lines[2] == "u@h:~$ X")
        #expect(screen.x == 8 && screen.y == 2)
    }

    @Test func wrappedFileTailAndShortTailSurviveRedraw() {
        let prompt = "u@h:~$ "
        for tail in ["}", String(repeating: "f", count: 40)] {
            let screen = exercise([.output(prompt), .beginInput, .output("cat f\r\n" + tail + "\r" + prompt)], cols: 32)
            #expect(screen.lines.dropFirst().joined() == tail + prompt)
            #expect(screen.x == (tail.count + prompt.count) % 32)
            #expect(screen.y == 1 + (tail.count + prompt.count) / 32)
        }
    }

    @Test func matchingPromptCanWrapAndScroll() {
        let prompt = "u@host:/very/long/directory$ "
        for scroll in [false, true] {
            let screen = exercise([.output(prompt), .beginInput,
                .output("cat f\r\n" + (scroll ? "\r\n\r\n" : "") + "}\r" + prompt)], cols: 20)
            let y = scroll ? 4 : 3
            #expect(screen.lines[y - 1] == "}u@host:/very/long/d")
            #expect(screen.lines[y] == "irectory$ ")
            #expect(screen.x == 10 && screen.y == y)
        }
    }

    @Test func multipleWrappedRowsInOneRead() {
        let prompt = "user@host:/a/deeply/nested/directory$ "
        let screen = exercise([.output(prompt), .beginInput, .output("x\r\n}\r" + prompt)], cols: 12, rows: 12)
        #expect(screen.lines[4...7].joined() == "}" + prompt)
        #expect(screen.x == (1 + prompt.count) % 12 && screen.y == 7)
    }

    @Test func coloredUnicodePromptKeepsItsTailAndCursor() {
        let prompt = "\u{1b}[32mu@h:\u{1b}[0m/远程/开发目录$ "
        let prefix: [Event] = [.output(prompt), .beginInput]
        let expected = exercise(prefix + [.output("cat f\r\n末}" + prompt)], cols: 16)
        let screen = exercise(prefix + [.output("cat f\r\n末}\r\u{1b}[2K" + prompt)], cols: 16)
        #expect(screen == expected)
    }

    @Test func movingWideGlyphPastMarginLeavesNoStaleCell() {
        let prompt = "u@h:1234567890123中x$ "
        let prefix: [Event] = [.output(prompt), .beginInput]
        let expected = exercise(prefix + [.output("cat f\r\n}}" + prompt)], cols: 20)
        #expect(exercise(prefix + [.output("cat f\r\n}}\r" + prompt)], cols: 20) == expected)
    }

    @Test func literalPromptSuffixSurvivesTwoRedraws() {
        let prompt = "u@h:~$ "
        let tail = "example " + prompt
        let screen = exercise([.output(prompt), .beginInput,
            .output("cat f\r\n" + tail + "\r" + prompt + "\r" + prompt)], cols: 32)
        #expect(screen.lines[1] == tail + prompt)
        #expect(screen.x == (tail + prompt).count && screen.y == 1)
    }
}
