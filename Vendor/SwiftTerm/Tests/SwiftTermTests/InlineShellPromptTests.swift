// SPDX-License-Identifier: GPL-3.0-only
import SwiftTerm
import Testing

struct InlineShellPromptTests {
    private enum Event {
        case output(String), beginInput, resize(Int)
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
                case .resize(let width):
                    terminal.resize(cols: width, rows: rows)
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

    @Test func idlePromptRedrawBeforeNextInput() {
        let prompt = "\u{1b}[32muser@staging:/example/data/demo-中文目录\u{1b}[0m$ "
        let events: [Event] = [.output(prompt), .beginInput,
            .output("ll\r\nwatchdog_for_py.sh\r\n" + prompt + "\r" + prompt),
            .beginInput, .output("cd ..")]
        let screen = exercise(events, cols: 106)
        #expect(screen == exercise(events, cols: 106, enabled: false))
    }

    @Test func clearScreenThenRedrawEditedLine() {
        // Ctrl-L starts editing on the old row. Readline clears the display,
        // echoes the first key, then redraws without another input boundary.
        for path in ["/example/data/demo-中文目录", "/example/data/demo-abcdefgh", "/中"] {
            let prompt = "\u{1b}[32muser@\u{1b}[33mstaging\u{1b}[0m:\u{1b}[32m" + path + "\u{1b}[0m$ "
            let events: [Event] = [.output("previous\r\n" + prompt), .beginInput,
                .output("\u{1b}[H\u{1b}[2J" + prompt), .output("l"),
                .output("\r\u{1b}[K\r" + prompt + "l")]
            let screen = exercise(events, cols: 102)
            #expect(screen == exercise(events, cols: 102, enabled: false))
        }
    }

    @Test func clearScreenKeepsDraftAndFollowingUnterminatedOutput() {
        let prompt = "u@h:~$ "
        let events: [Event] = [.output(prompt), .beginInput,
            .output("ca\u{1b}[H\u{1b}[2J" + prompt + "ca"),
            .output("t\r" + prompt + "cat f\r\n}\r" + prompt)]
        let screen = exercise(events, cols: 32)
        #expect(screen.lines[0] == prompt + "cat f")
        #expect(screen.lines[1] == "}" + prompt)
        #expect(screen.x == prompt.count + 1 && screen.y == 1)
    }

    @Test func clearScreenThenRepaintPromptWithoutEchoingKeyAgain() {
        let prompt = "login@host:/example$ "
        let events: [Event] = [.output(prompt), .beginInput,
            .output("\u{1b}[H\u{1b}[2J\u{1b}[3J" + prompt + "l"),
            .output("\r" + prompt + "\u{1b}[C")]
        let screen = exercise(events, cols: 80)
        #expect(screen.lines[0] == prompt + "l")
        #expect(screen.x == prompt.count + 1 && screen.y == 0)
    }

    @Test func idlePromptSurvivesRepeatedEraseAndRedraw() {
        let prompt = "u@h:~$ "
        let redraw = "\r\u{1b}[2K" + prompt
        let events: [Event] = [.output(prompt), .beginInput,
            .output("ls\r\n" + prompt + redraw + redraw), .beginInput, .output("pwd")]
        let screen = exercise(events, cols: 32)
        #expect(screen.lines[1] == prompt + "pwd")
        #expect(screen.x == prompt.count + 3 && screen.y == 1)
    }

    @Test func redrawAfterPromptPrintedDirectlyOnFileTail() {
        let colored = "\u{1b}[32muser@\u{1b}[33mstaging\u{1b}[0m:\u{1b}[32m/example/data/demo-中文目录\u{1b}[0m$ "
        for (prompt, start) in [(colored, ""), (colored, "\u{1b}[?2004h"), ("u@h:~$ ", "\u{1b}[?2004h")] {
            let redraw = "\r\u{1b}[K\r" + prompt
            let events: [Event] = [.output(start + prompt), .beginInput,
                .output("cat data.json\r\n\u{1b}[?2004l\r{\r\n  \"demo\": 1\r\n}" + start + prompt)]
            let expected = exercise(events, cols: 108, enabled: false)
            let screen = exercise(events + [.output(redraw + redraw)], cols: 108)
            #expect(screen == expected)
            let resized = exercise(events + [.resize(109), .output(redraw)], cols: 108)
            #expect(resized == expected)
        }
    }

    @Test func redrawOfWrappedReadlinePromptStartsOnFileTailRow() {
        let prompt = "user@staging:/long/directory$ "
        let start = "\u{1b}[?2004h"
        let events: [Event] = [.output(start + prompt), .beginInput,
            .output("cat f\r\n\u{1b}[?2004l\r}" + start + prompt), .resize(25)]
        let eraseBothRows = "\r\u{1b}[K\r\u{1b}[A\u{1b}[K\r"
        let screen = exercise(events + [.output(eraseBothRows + prompt)], cols: 24)
        #expect(screen.lines[2] + screen.lines[3] == "}" + prompt)
        #expect(screen.x == 1 + prompt.count - 25 && screen.y == 3)
    }

    @Test func literalPromptBeforeReadlineMarkerIsFileContent() {
        for prompt in ["u@h:~$ ", "\u{1b}[32mu@h:~\u{1b}[0m$ "] {
            let tail = "日志 " + prompt
            let events: [Event] = [.output(prompt), .beginInput,
                .output("cat f\r\n" + tail + "\u{1b}[?2004h")]
            let screen = exercise(events + [.output("\r\u{1b}[K" + prompt)], cols: 64)
            #expect(screen == exercise(events + [.output(prompt)], cols: 64, enabled: false))
        }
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
