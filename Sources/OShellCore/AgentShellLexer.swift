// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct ShellPipelineSegment {
    public fileprivate(set) var argv = [String]()
    /// Operator following this segment.
    public fileprivate(set) var connector: String?
    public fileprivate(set) var hasWriteRedirection = false
    public fileprivate(set) var hasExpansionOrSubshell = false
    public fileprivate(set) var hasUnclosedQuote = false
    public fileprivate(set) var hasAssignments = false
    public fileprivate(set) var requiresReview = false
}

/// Extract literal words for policy decisions. Submitted source is never reconstructed from argv.
public enum AgentShellLexer {
    public static func scan(_ command: String) throws -> [ShellPipelineSegment] {
        let bytes = Array(command.utf8.prefix(32_769))
        guard bytes.count <= 32_768, bytes.allSatisfy({ $0 >= 32 && $0 != 127 || $0 == 9 || $0 == 10 }) else {
            throw ModelError.invalid("命令超过 32768 字节或包含非法控制字符。")
        }
        var result = [ShellPipelineSegment](), segment = ShellPipelineSegment()
        var word = [UInt8](), started = false, plain = true, quote: UInt8?
        var redirection: String?, i = 0

        func finishWord() {
            guard started else { return }
            let literal = String(decoding: word, as: UTF8.self)
            if let op = redirection {
                let discard = [">", "2>"].contains(op) && literal == "/dev/null"
                let mergeStreams = op == "2>&" && literal == "1"
                if op.contains(">") {
                    if !discard && !mergeStreams { segment.hasWriteRedirection = true }
                } else { segment.requiresReview = true }
                redirection = nil
            } else if segment.argv.isEmpty, let equals = literal.firstIndex(of: "="),
                      literal[..<equals].range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil {
                segment.hasAssignments = true
            } else { segment.argv.append(literal) }
            word.removeAll(keepingCapacity: true); started = false; plain = true
        }
        func endSegment(_ connector: String?) {
            finishWord()
            if redirection != nil { segment.requiresReview = true; redirection = nil }
            if segment.argv.isEmpty && !segment.hasAssignments && !segment.hasWriteRedirection &&
                !segment.requiresReview && !segment.hasUnclosedQuote && (connector == "\n" || connector == nil) { return }
            segment.connector = connector
            result.append(segment); segment = ShellPipelineSegment()
        }

        while i < bytes.count {
            let c = bytes[i]; i += 1
            let next: UInt8? = i < bytes.count ? bytes[i] : nil
            if let delimiter = quote {
                if c == delimiter { quote = nil; continue }
                if delimiter == 34 {
                    if c == 36 || c == 96 { segment.hasExpansionOrSubshell = true }
                    if c == 92, let next, [34, 36, 92, 96, 10].contains(next) {
                        if next != 10 { word.append(next) }; i += 1; continue
                    }
                }
                word.append(c); continue
            }
            switch c {
            case 32, 9: finishWord()
            case 39, 34: quote = c; plain = false; started = true
            case 92:
                plain = false
                if let next {
                    if next != 10 { word.append(next); started = true }
                    i += 1
                } else { segment.requiresReview = true }
            case 35 where !started:
                // Interactive shell comment handling depends on shell options.
                segment.requiresReview = true
                while i < bytes.count && bytes[i] != 10 { i += 1 }
            case _ where c == 60 || c == 62 || c == 38 && next == 62:
                var op = ""
                if started, plain, !word.isEmpty, word.allSatisfy({ (48...57).contains($0) }) {
                    op = String(decoding: word, as: UTF8.self); word.removeAll(); started = false
                }
                finishWord()
                if redirection != nil { segment.requiresReview = true }
                op.append(Character(UnicodeScalar(c)))
                if let next, c == 62 && [62, 124, 38].contains(next) ||
                    c == 60 && [60, 62, 38].contains(next) || c == 38 && next == 62 {
                    op.append(Character(UnicodeScalar(next))); i += 1
                }
                if next == 40 { segment.hasExpansionOrSubshell = true }
                redirection = op
            case 10, 59, 124, 38:
                var connector = String(UnicodeScalar(c))
                if c == next && (c == 124 || c == 38) { connector += connector; i += 1 }
                endSegment(connector)
            default:
                if [36, 96, 40, 41, 123, 125, 42, 63, 91, 126].contains(c) { segment.hasExpansionOrSubshell = true }
                if [33, 94, 61].contains(c) && !started { segment.requiresReview = true }
                started = true; word.append(c)
            }
        }
        segment.hasUnclosedQuote = quote != nil
        endSegment(nil)
        guard let last = result.last(where: { !$0.argv.isEmpty || $0.hasAssignments || $0.hasWriteRedirection }) else {
            throw ModelError.invalid("命令为空。")
        }
        if let connector = last.connector, ["|", "&&", "||"].contains(connector) {
            throw ModelError.invalid("连接符 " + connector + " 后缺少命令。")
        }
        return result
    }
}
