// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Some SSH shells redraw their prompt from column zero after unterminated
/// output. Keep the overwritten cells only if the shell prints the entire
/// prompt previously observed by the host. Ordinary CR output renders immediately.
final class InlineShellPrompt {
    let text: String
    private let bytes: [UInt8]
    private struct Redraw {
        var rows: [(line: BufferLine, generation: UInt64)]
        let end: Int
        var column = 0
        var matched = 0
        var prefix: [CharData]?
    }
    private var redraw: Redraw?
    private weak var inputRow: BufferLine?
    private var inputColumn = 0
    init(_ text: String) {
        self.text = text
        bytes = Array(text.utf8)
    }

    func cancel() { redraw = nil }

    func leaveLine() { cancel(); inputRow = nil }

    private func prefixColumn(in line: BufferLine, end: Int, terminal: Terminal) -> Int {
        let previous = line.translateToString(endCol: end, skipNullCellsFollowingWide: true,
                                               characterProvider: terminal.getCharacter(for:))
        guard previous.hasSuffix(text) else { return end }
        var column = 0
        for _ in previous.dropLast(text.count) {
            column += max(1, line.getWidth(index: column))
        }
        return column
    }

    func beganEditing(in terminal: Terminal) {
        let buffer = terminal.buffer
        let line = buffer.lines[buffer.yBase + buffer.y]
        inputRow = line
        inputColumn = prefixColumn(in: line, end: min(line.count, buffer.x), terminal: terminal)
    }

    func carriageReturn(in terminal: Terminal) {
        let buffer = terminal.buffer
        guard !terminal.isCurrentBufferAlternate, terminal.mouseMode == .off,
              !terminal.marginMode, !terminal.originMode, !terminal.insertMode else { cancel(); return }
        guard buffer.x > 0 else { return }
        let row = buffer.yBase + buffer.y
        var previous = row
        while previous > max(0, row - 64), buffer.lines[previous].isWrapped {
            previous -= 1
            if buffer.lines[previous] === inputRow { cancel(); return }
        }
        let line = buffer.lines[row]
        redraw = Redraw(rows: [(line, line.generation)], end: min(line.count, buffer.x))
    }

    // Snapshot lazily. The usual CR LF pair never copies a row.
    private func snapshot(in terminal: Terminal) -> Bool {
        let buffer = terminal.buffer
        guard let state = redraw, let last = state.rows.last, buffer.x == state.column,
              last.line === buffer.lines[buffer.yBase + buffer.y],
              last.line.generation == last.generation,
              state.rows[0].line.generation == state.rows[0].generation else { cancel(); return false }
        if state.prefix != nil { return true }
        let line = state.rows[0].line
        // Only a row observed at input or restored by us has a known prompt
        // boundary. An identical suffix in command output is literal file data.
        let end = inputRow === line ? inputColumn : min(state.end, line.getTrimmedLength())
        guard end > 0 else { cancel(); return false }
        redraw?.prefix = (0..<end).map { line[$0] }
        return true
    }

    func willErase(from column: Int, in terminal: Terminal) {
        guard redraw != nil else { return }
        guard column == 0, redraw?.matched == 0 else { cancel(); return }
        _ = snapshot(in: terminal)
    }

    func didWrite(in terminal: Terminal) {
        guard let state = redraw, let last = state.rows.last else { return }
        let buffer = terminal.buffer
        let current = buffer.yBase + buffer.y
        var previous = current
        // A single print callback may cross several rows, including during a scroll.
        while buffer.lines[previous] !== last.line {
            guard state.matched > 0, previous > buffer.yBase, buffer.lines[previous].isWrapped else {
                cancel(); return
            }
            previous -= 1
        }
        redraw?.rows[state.rows.count - 1].generation = last.line.generation
        for index in previous..<current {
            let line = buffer.lines[index + 1]
            redraw?.rows.append((line, line.generation))
        }
        redraw?.column = buffer.x
    }

    func willPrint(_ data: ArraySlice<UInt8>, in terminal: Terminal) {
        guard let state = redraw else { return }
        let remaining = bytes.dropFirst(state.matched)
        let count = min(remaining.count, data.count)
        guard data.prefix(count).elementsEqual(remaining.prefix(count)), snapshot(in: terminal) else {
            cancel(); return
        }
        guard count == remaining.count, let prefix = redraw?.prefix else {
            redraw?.matched += count
            return
        }
        // Earlier fragments already rendered normally, including their SGR attributes.
        // Put them after the restored tail and let the terminal wrap cells as usual.
        cancel()
        let buffer = terminal.buffer
        let firstY = buffer.y - (state.rows.count - 1)
        guard firstY >= 0, state.rows.enumerated().allSatisfy({ offset, row in
            row.line === buffer.lines[buffer.yBase + firstY + offset] && row.line.generation == row.generation
        }) else { return }
        let first = state.rows[0].line
        inputRow = first
        inputColumn = prefix.count
        var printed = [CharData]()
        let blank = CharData(attribute: terminal.eraseAttr())
        for (index, row) in state.rows.enumerated() {
            let end = index == state.rows.count - 1 ? buffer.x : row.line.count
            for column in 0..<end {
                let cell = row.line[column]
                if cell.code != 0, cell.width > 0 { printed.append(cell) }
            }
            // A shifted wide glyph may wrap before the last cell. Remove the
            // provisional text there, even if the second pass never visits it.
            row.line.replaceCells(start: 0, end: end, fillData: blank)
        }
        buffer.y = firstY
        for (column, cell) in prefix.enumerated() { first[column] = cell }
        terminal.updateRange(buffer.y)
        buffer.x = prefix.count
        for cell in printed {
            buffer.insertCharacter(cell, resolvePayload: { cell.payload })
        }
        terminal.updateRange(buffer.y)
    }
}
