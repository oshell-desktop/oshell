// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Operates on literal argv supplied by AgentShellLexer.
enum AgentQueryPolicy {
    /// Extract positional operands while skipping values consumed by flags in `valueFlags`.
    private static func positionalOperands(_ args: [String], valueFlags: Set<String> = []) -> [String] {
        var result = [String](), index = 0, literalOnly = false
        while index < args.count {
            let arg = args[index]; index += 1
            if !literalOnly {
                if arg == "--" { literalOnly = true; continue }
                if valueFlags.contains(arg) { index += 1; continue }
                if arg.hasPrefix("-") && arg != "-" { continue }
            }
            result.append(arg)
        }
        return result
    }

    private static func hasFileInput(_ files: [String], piped: Bool) -> Bool {
        piped || (!files.isEmpty && !files.contains("-"))
    }

    /// nl and column accept grouped short options. A value can follow its flag
    /// in the same word or consume the next word, even when it looks like a file.
    private static func filterHasInput(_ args: [String], flags: String, valueFlags: String, piped: Bool) -> Bool {
        var words = args.makeIterator(), files = [String]()
        while let word = words.next() {
            if word == "--" {
                files.append(contentsOf: words)
                break
            }
            guard word.hasPrefix("-"), word != "-" else { files.append(word); continue }
            var letters = word.dropFirst()
            while let flag = letters.popFirst() {
                if valueFlags.contains(flag) {
                    if letters.isEmpty && words.next() == nil { return false }
                    break
                }
                guard flags.contains(flag) else { return false }
            }
        }
        return hasFileInput(files, piped: piped)
    }

    static func allows(_ words: [String], hasPipeInput: Bool = false) -> Bool {
        guard let name = words.first else { return false }
        let args = Array(words.dropFirst())
        let options = args.prefix { $0 != "--" }.filter { $0.hasPrefix("-") && $0 != "-" }
        switch name {
        case "pwd", "whoami", "uptime", "hostname", "env", "locale", "vm_stat", "iostat":
            return args.isEmpty
        case "id", "groups", "sw_vers", "ls", "realpath", "readlink", "basename", "dirname",
             "du", "df", "ps", "pgrep", "printenv", "which", "whereis", "type":
            return true
        case "cat", "wc":
            return hasFileInput(positionalOperands(args), piped: hasPipeInput)
        case "nl":
            return filterHasInput(args, flags: "p", valueFlags: "bdfhilnsvw", piped: hasPipeInput)
        case "column":
            return filterHasInput(args, flags: "tx", valueFlags: "cs", piped: hasPipeInput)
        case "head":
            return hasFileInput(positionalOperands(args, valueFlags: ["-n", "-c", "--lines", "--bytes"]), piped: hasPipeInput)
        case "date":
            return args.allSatisfy { $0 == "-u" || $0.hasPrefix("+") }
        case "uname":
            return options.count == args.count && options.allSatisfy { ["-a", "-s", "-n", "-r", "-v", "-m", "-p", "-i", "-o"].contains($0) }
        case "tail":
            guard !options.contains(where: { $0.hasPrefix("--follow") || (!$0.hasPrefix("--") && ($0.contains("f") || $0.contains("F"))) }) else { return false }
            return hasFileInput(positionalOperands(args, valueFlags: ["-n", "-c", "--lines", "--bytes"]), piped: hasPipeInput)
        case "grep", "egrep", "fgrep":
            guard options.allSatisfy({ ["-i", "-v", "-n", "-r", "-R", "-l", "-c", "-w", "-F", "-E", "-e", "--line-number"].contains($0) }) else { return false }
            let explicitPattern = options.contains("-e")
            let operands = positionalOperands(args, valueFlags: ["-e"])
            let files = explicitPattern ? operands : Array(operands.dropFirst())
            guard explicitPattern || !operands.isEmpty else { return false }
            return hasFileInput(files, piped: hasPipeInput)
        case "rg", "ag":
            guard options.allSatisfy({ ["-i", "-v", "-n", "-l", "-c", "-w", "-F", "-e", "--files", "--hidden", "--line-number"].contains($0) }) else { return false }
            if options.contains("--files") { return !positionalOperands(args).contains("-") }
            let explicitPattern = options.contains("-e")
            let operands = positionalOperands(args, valueFlags: ["-e"])
            let files = explicitPattern ? operands : Array(operands.dropFirst())
            guard explicitPattern || !operands.isEmpty else { return false }
            return !files.contains("-") && (hasPipeInput || !files.isEmpty)
        case "find":
            return args.allSatisfy { !$0.hasPrefix("-") || ["--", "-name", "-iname", "-type", "-path", "-maxdepth", "-mindepth", "-size", "-mtime", "-print", "-print0"].contains($0) }
        case "fd":
            return args.allSatisfy { !$0.hasPrefix("-") || ["--", "-t", "--type", "-e", "--extension", "-H", "--hidden", "-i", "-d", "--max-depth"].contains($0) }
        case "sort":
            guard options.allSatisfy({ ["-r", "-n", "-u", "-f", "-V", "-h", "-b"].contains($0) }) else { return false }
            return hasFileInput(positionalOperands(args), piped: hasPipeInput)
        case "stat":
            return options.allSatisfy { ["-f", "-c", "-L", "-l", "-x", "-s", "--format"].contains($0) } && !positionalOperands(args, valueFlags: ["-f", "-c", "--format"]).isEmpty
        case "file", "tree":
            return options.allSatisfy { ["-b", "-L", "-h", "-l", "--mime", "--mime-type", "-s"].contains($0) } && (name == "tree" || !positionalOperands(args, valueFlags: ["-L"]).isEmpty)
        case "uniq":
            let files = positionalOperands(args)
            guard files.count <= 1, options.allSatisfy({ ["-c", "-d", "-u", "-i"].contains($0) }) else { return false }
            return hasFileInput(files, piped: hasPipeInput)
        case "jq", "yq":
            // Restrict automatic evaluation to field selection and array traversal.
            let operands = positionalOperands(args)
            guard let expression = operands.first else { return false }
            let files = Array(operands.dropFirst())
            return options.allSatisfy { ["-c", "-r", "-M"].contains($0) } &&
                expression.range(of: #"^\.[a-zA-Z0-9_.\[\]]*$"#, options: .regularExpression) != nil &&
                hasFileInput(files, piped: hasPipeInput)
        case "sed":
            let operands = args.drop(while: { ["-n", "-E", "-r"].contains($0) })
            guard let program = operands.first, operands.dropFirst().allSatisfy({ !$0.hasPrefix("-") || $0 == "-" }) else { return false }
            let files = Array(operands.dropFirst())
            // Parse only self-contained read filters. Embedded commands, additional
            // expressions and sed's write/execute suffixes require approval.
            return program.range(of: #"\A(?:[0-9$]+(?:,[0-9$]+)?|/[^/\\\n;]*/)?(?:[pdq]|s/[^/\\\n;]*/[^/\\\n;]*/[gIp0-9]*)\z"#, options: .regularExpression) != nil &&
                hasFileInput(files, piped: hasPipeInput)
        case "awk":
            guard options.isEmpty, let program = args.first else { return false }
            let files = Array(args.dropFirst())
            return program.range(of: #"\A\s*(?:/[^/\\\n]*/\s*)?(?:\{\s*print(\s+\$[0-9]+(\s*,\s*\$[0-9]+)*)?\s*\})?\s*\z"#, options: .regularExpression) != nil &&
                files.allSatisfy { !$0.contains("=") } &&
                hasFileInput(files, piped: hasPipeInput)
        case "lsof", "netstat", "ss":
            return args.allSatisfy { ["-n", "-a", "-l", "-i", "-p", "-t", "-u", "-an", "-lnt", "-lntu"].contains($0) }
        case "ifconfig": return args.isEmpty || args == ["-a"]
        case "ip": return args.count == 2 && ["addr", "route", "link"].contains(args[0]) && ["show", "list"].contains(args[1])
        case "ping":
            return args.count == 3 && args[0] == "-c" && Int(args[1]).map { (1...10).contains($0) } == true && !args[2].hasPrefix("-")
        case "host", "dig", "nslookup":
            return args.count == 1 && !args[0].isEmpty && args[0].utf8.allSatisfy { asciiWord.contains($0) } && !args[0].hasPrefix("-")
        case "cut":
            return hasFileInput(positionalOperands(args, valueFlags: ["-d", "-f", "-c", "-b"]), piped: hasPipeInput)
        case "tr":
            let sets = positionalOperands(args)
            return hasPipeInput && (1...2).contains(sets.count)
        case "command": return args.count >= 2 && args[0] == "-v"
        case "git":
            var index = 0
            while index < args.count {
                if args[index] == "--no-pager" { index += 1 }
                else if args[index] == "-C" && index + 1 < args.count { index += 2 }
                else { break }
            }
            guard index < args.count else { return false }
            let subcommand = args[index], parameters = args.dropFirst(index + 1)
            switch subcommand {
            case "branch": return parameters.allSatisfy { ["-a", "-r", "-v", "--list", "--show-current"].contains($0) }
            case "tag": return (parameters.first == "-l" || parameters.first == "--list") && parameters.dropFirst().allSatisfy { !$0.hasPrefix("-") }
            case "remote": return parameters.elementsEqual(["-v"])
            case "status", "diff", "log", "show", "rev-parse", "ls-files", "blame", "shortlog", "describe":
                return parameters.allSatisfy { arg in
                    !arg.hasPrefix("-") || ["--", "-s", "-b", "-p", "-n", "--stat", "--short", "--oneline", "--porcelain", "--cached", "--staged", "--name-only", "--abbrev-ref", "--verify"].contains(arg) ||
                        arg.hasPrefix("--grep=") || arg.dropFirst().allSatisfy { $0.isNumber }
                }
            default: return false
            }
        case "docker", "podman":
            if args.first == "ps" { break }
            var parameters = args[...]
            let compose = parameters.first == "compose"
            if compose {
                parameters = parameters.dropFirst()
                guard ["ps", "config", "logs"].contains(parameters.first ?? "") else { return false }
            }
            guard let verb = parameters.first else { return false }
            let rest = parameters.dropFirst()
            if verb == "stats" { return rest.elementsEqual(["--no-stream"]) }
            guard ["ps", "logs", "images", "inspect", "version", "info"].contains(verb) || compose && verb == "config" else { return false }
            return rest.allSatisfy { !$0.hasPrefix("-") || ["--tail", "--since", "-a", "-q"].contains($0) }
        case "kubectl":
            guard let verb = args.first else { return false }
            if verb == "config" { return args == ["config", "current-context"] || args == ["config", "get-contexts"] }
            guard ["get", "describe", "logs", "version", "cluster-info", "api-resources"].contains(verb) else { return false }
            return args.dropFirst().allSatisfy { !$0.hasPrefix("-") || ["-n", "--namespace", "--all-namespaces", "-A", "--previous"].contains($0) }
        case "free": break
        default: return false
        }
        if name == "free" {
            // No refresh interval or unbounded repeat mode.
            let flags: Set<String> = ["-b", "-k", "-m", "-g", "-h", "-w", "-t", "--bytes", "--kibi", "--mebi", "--gibi", "--human", "--wide", "--total", "--si"]
            return args.allSatisfy { flags.contains($0) }
        }
        guard args.first == "ps" else { return false }
        var index = 1
        while index < args.count {
            let arg = args[index]; index += 1
            if ["-a", "--all", "-q", "--quiet", "--no-trunc"].contains(arg) { continue }
            let flag: String, value: String
            if let equals = arg.firstIndex(of: "=") {
                flag = String(arg[..<equals]); value = String(arg[arg.index(after: equals)...])
            } else {
                guard index < args.count else { return false }
                flag = arg; value = args[index]; index += 1
            }
            switch flag {
            case "--format": guard containerFormat(value) else { return false }
            case "-n", "--last": guard let count = Int(value), (1...1000).contains(count) else { return false }
            case "-f", "--filter":
                let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2, ["id", "name", "status"].contains(String(parts[0])), !parts[1].isEmpty,
                      parts[1].utf8.allSatisfy({ asciiWord.contains($0) }) else { return false }
            default: return false
            }
        }
        return true
    }

    private static let asciiWord = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./-:".utf8)
    private static let field = try! NSRegularExpression(pattern: #"\{\{\.(ID|Image|Command|CreatedAt|RunningFor|Ports|State|Status|Size|Names|Labels|Mounts|Networks)\}\}"#)
    private static func containerFormat(_ value: String) -> Bool {
        if value == "json" { return true }
        let format = value.hasPrefix("table ") ? String(value.dropFirst(6)) : value
        let range = NSRange(format.startIndex..<format.endIndex, in: format)
        guard field.numberOfMatches(in: format, range: range) > 0 else { return false }
        let separators = field.stringByReplacingMatches(in: format, range: range, withTemplate: "")
            .replacingOccurrences(of: "\\t", with: "").replacingOccurrences(of: "\\n", with: "")
        return separators.allSatisfy { $0 == " " || $0 == "|" }
    }
}
