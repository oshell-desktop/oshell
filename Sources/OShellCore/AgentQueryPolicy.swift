// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Operates on literal argv supplied by AgentShellLexer.
enum AgentQueryPolicy {
    static func allows(_ words: [String]) -> Bool {
        guard let name = words.first else { return false }
        let args = Array(words.dropFirst())
        let options = args.filter { $0.hasPrefix("-") }
        switch name {
        case "pwd", "whoami", "uptime", "hostname", "env", "locale", "vm_stat", "iostat":
            return args.isEmpty
        case "id", "groups", "sw_vers", "ls", "realpath", "readlink", "basename", "dirname",
             "du", "df", "cat", "wc", "head", "ps", "pgrep", "printenv", "which", "whereis", "type":
            return true
        case "date":
            return args.allSatisfy { $0 == "-u" || $0.hasPrefix("+") }
        case "uname":
            return options.count == args.count && options.allSatisfy { ["-a", "-s", "-n", "-r", "-v", "-m", "-p", "-i", "-o"].contains($0) }
        case "tail":
            return !options.contains { $0.hasPrefix("--follow") || (!$0.hasPrefix("--") && ($0.contains("f") || $0.contains("F"))) }
        case "grep", "egrep", "fgrep", "rg", "ag":
            return options.allSatisfy { ["-i", "-v", "-n", "-r", "-R", "-l", "-c", "-w", "-F", "-E", "-e", "--files", "--hidden", "--line-number", "--"].contains($0) }
        case "find":
            return options.allSatisfy { ["-name", "-iname", "-type", "-path", "-maxdepth", "-mindepth", "-size", "-mtime", "-print", "-print0"].contains($0) }
        case "fd":
            return options.allSatisfy { ["-t", "--type", "-e", "--extension", "-H", "--hidden", "-i", "-d", "--max-depth"].contains($0) }
        case "sort":
            return options.allSatisfy { ["-r", "-n", "-u", "-f", "-V", "-h", "-b"].contains($0) }
        case "stat":
            return options.allSatisfy { ["-f", "-c", "-L", "-l", "-x", "-s", "--format", "--"].contains($0) }
        case "file", "tree":
            return options.allSatisfy { ["-b", "-L", "-h", "-l", "--mime", "--mime-type", "-s"].contains($0) }
        case "uniq":
            return args.filter { !$0.hasPrefix("-") }.count <= 1 && options.allSatisfy { ["-c", "-d", "-u", "-i"].contains($0) }
        case "jq", "yq":
            // Restrict automatic evaluation to field selection and array traversal.
            guard let expression = args.first(where: { !$0.hasPrefix("-") }) else { return false }
            return options.allSatisfy { ["-c", "-r", "-M"].contains($0) } &&
                expression.range(of: #"^\.[a-zA-Z0-9_.\[\]]*$"#, options: .regularExpression) != nil
        case "sed":
            let operands = args.drop(while: { ["-n", "-E", "-r"].contains($0) })
            guard let program = operands.first, operands.dropFirst().allSatisfy({ !$0.hasPrefix("-") }) else { return false }
            // Parse only self-contained read filters. Embedded commands, additional
            // expressions and sed's write/execute suffixes require approval.
            return program.range(of: #"\A(?:[0-9$]+(?:,[0-9$]+)?|/[^/\\\n;]*/)?(?:[pdq]|s/[^/\\\n;]*/[^/\\\n;]*/[gIp0-9]*)\z"#, options: .regularExpression) != nil
        case "awk":
            guard options.isEmpty, let program = args.first else { return false }
            return program.range(of: #"\A\s*(?:/[^/\\\n]*/\s*)?(?:\{\s*print(\s+\$[0-9]+(\s*,\s*\$[0-9]+)*)?\s*\})?\s*\z"#, options: .regularExpression) != nil &&
                args.dropFirst().allSatisfy { !$0.contains("=") }
        case "lsof", "netstat", "ss":
            return args.allSatisfy { ["-n", "-a", "-l", "-i", "-p", "-t", "-u", "-an", "-lnt", "-lntu"].contains($0) }
        case "ifconfig": return args.isEmpty || args == ["-a"]
        case "ip": return args.count == 2 && ["addr", "route", "link"].contains(args[0]) && ["show", "list"].contains(args[1])
        case "ping":
            return args.count == 3 && args[0] == "-c" && Int(args[1]).map { (1...10).contains($0) } == true && !args[2].hasPrefix("-")
        case "host", "dig", "nslookup":
            return args.count == 1 && !args[0].isEmpty && args[0].utf8.allSatisfy { asciiWord.contains($0) } && !args[0].hasPrefix("-")
        case "cut", "tr", "nl", "column":
            return true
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
