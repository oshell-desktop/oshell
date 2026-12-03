// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Darwin
import CryptoKit

/// Only protocol data crosses the Agent endpoint. No configuration or credential models.
public indirect enum AgentValue: Codable, Equatable, Sendable {
    case object([String: AgentValue]), array([AgentValue]), string(String), number(Int), bool(Bool), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let x = try? c.decode(Bool.self) { self = .bool(x) }
        else if let x = try? c.decode(Int.self) { self = .number(x) }
        else if let x = try? c.decode(String.self) { self = .string(x) }
        else if let x = try? c.decode([String: AgentValue].self) { self = .object(x) }
        else { self = .array(try c.decode([AgentValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let x): try c.encode(x)
        case .array(let x): try c.encode(x)
        case .string(let x): try c.encode(x)
        case .number(let x): try c.encode(x)
        case .bool(let x): try c.encode(x)
        case .null: try c.encodeNil()
        }
    }
    public var string: String? { if case .string(let x) = self { return x }; return nil }
    public var number: Int? { if case .number(let x) = self { return x }; return nil }
    public var bool: Bool? { if case .bool(let x) = self { return x }; return nil }
    public subscript(_ key: String) -> AgentValue { if case .object(let x) = self { return x[key] ?? .null }; return .null }
}
public struct AgentRequest: Codable, Sendable {
    public let credential: String
    public let tool: String
    public let arguments: AgentValue
    public init(credential: String, tool: String, arguments: AgentValue) { self.credential = credential; self.tool = tool; self.arguments = arguments }
}
public struct AgentResponse: Codable, Sendable {
    public let result: AgentValue
    public let error: String?
    public init(result: AgentValue = .null, error: String? = nil) { self.result = result; self.error = error }
}
public enum AgentIPC {
    /// Only connection failures are retryable. Framing, decoding, peer identity
    /// and application errors must not trigger automatic request replay.
    public enum TransportFailure: Error, LocalizedError {
        case unavailable, disconnected
        public var errorDescription: String? {
            switch self {
            case .unavailable: return "无法连接 OShell Agent 服务；服务开启后，下次请求会自动重连，无需重新配对。"
            case .disconnected: return "Agent 通道已关闭或超时；不能据此判断命令是否执行或停止。"
            }
        }
    }
    public static let maxFrame = 262_144
    public static func directory(root: URL) throws -> URL {
        let hash = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        let url = URL(fileURLWithPath: "/tmp/oshell-agent-\(geteuid())-\(hash)")
        if mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw ModelError.invalid("无法创建 Agent 通道。") }
        var st = stat()
        guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_uid == geteuid(), st.st_mode & 0o077 == 0 else { throw ModelError.invalid("Agent 通道权限不正确。") }
        return url
    }
    public static func write<T: Encodable>(_ value: T, fd: Int32) throws {
        let payload = try JSONEncoder().encode(value)
        guard payload.count <= maxFrame else { throw ModelError.invalid("Agent 消息超出上限。") }
        var length = UInt32(payload.count).bigEndian
        let bytes = withUnsafeBytes(of: &length) { Data($0) } + payload
        try bytes.withUnsafeBytes { ptr in
            var sent = 0
            while sent < bytes.count {
                let n = Darwin.write(fd, ptr.baseAddress!.advanced(by: sent), bytes.count - sent)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw TransportFailure.disconnected }
                sent += n
            }
        }
    }
    private static func bytes(_ count: Int, fd: Int32) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { ptr in
            var read = 0
            while read < count {
                let n = Darwin.read(fd, ptr.baseAddress!.advanced(by: read), count - read)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw TransportFailure.disconnected }
                read += n
            }
        }; return data
    }
    public static func read<T: Decodable>(_ type: T.Type, fd: Int32) throws -> T {
        let size = try bytes(4, fd: fd).reduce(0) { ($0 << 8) | Int($1) }
        guard size > 0, size <= maxFrame else { throw ModelError.invalid("Agent 消息长度无效。") }
        return try JSONDecoder().decode(type, from: bytes(size, fd: fd))
    }
    public static func connect(path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ModelError.invalid("无法创建 Agent 连接。") }
        var ok = false; defer { if !ok { close(fd) } }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = try AuthIPC.address(path)
        let result = withUnsafePointer(to: &address) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        var uid: uid_t = 0, gid: gid_t = 0
        guard result == 0 else { throw TransportFailure.unavailable }
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { throw ModelError.invalid("Agent 服务身份不匹配，已拒绝连接。") }
        ok = true; return fd
    }
}
public enum AgentPermission: String, Codable, CaseIterable {
    case ask, assist, full
    public var title: String { switch self { case .ask: return "请求批准"; case .assist: return "帮我批准"; case .full: return "完全访问" } }
}
public enum AgentCommandDecision: Equatable {
    case deny(String), rejectInteractive(String), approve, automatic
}

public enum AgentCommandPolicy {
    public static func decide(_ command: String, permission: AgentPermission, sessionAllowlist: Set<String> = [],
                              readOnlyAutomation: Bool = false) -> AgentCommandDecision {
        let segments: [ShellPipelineSegment]
        do { segments = try AgentShellLexer.scan(command) }
        catch { return .deny(error.localizedDescription) }
        var automatic = permission != .ask
        var interactive: String?
        var hasPipeInput = false
        for segment in segments {
            let piped = hasPipeInput
            hasPipeInput = segment.connector == "|"
            guard let path = segment.argv.first, !path.isEmpty else { automatic = false; continue }
            let executable = URL(fileURLWithPath: path).lastPathComponent
            let args = Array(segment.argv.dropFirst())
            let options = args.prefix { $0 != "--" }.filter { $0.hasPrefix("-") }
            func shortFlag(_ letters: String) -> Bool {
                options.contains { !$0.hasPrefix("--") && $0.dropFirst().contains { letters.contains($0) } }
            }
            let recursive = shortFlag("rR") || options.contains("--recursive")
            if ["mkfs", "fdisk", "parted", "shutdown", "reboot", "halt", "poweroff"].contains(executable) ||
                executable.hasPrefix("mkfs.") || executable.hasPrefix("mkfs_") ||
                executable == "dd" && args.contains(where: { $0.hasPrefix("of=/dev/") }) ||
                executable == "diskutil" && (args.first?.lowercased().hasPrefix("erase") == true ||
                    args.first?.lowercased() == "partitiondisk" ||
                    args.first?.lowercased() == "apfs" && args.dropFirst().first?.lowercased().hasPrefix("delete") == true) ||
                executable == "rm" && recursive && args.contains(where: catastrophicTarget) {
                return .deny("已拦截可能破坏系统或整块磁盘的命令。")
            }
            let batchTop = executable == "top" && (args == ["-l", "1"] ||
                args == ["-b", "-n", "1"] || args == ["-n", "1", "-b"] || args == ["-b", "-n1"])
            if ["vim", "vi", "nvim", "nano", "emacs", "less", "more", "most", "htop", "btop", "tmux",
                "screen", "watch", "ftp", "sftp", "read", "exit", "logout", "exec", "login"].contains(executable) ||
                executable == "top" && !batchTop ||
                ["bash", "sh", "zsh", "fish", "ksh", "csh", "tcsh", "python", "python3", "node", "su"].contains(executable) && args.isEmpty {
                interactive = executable
            }
            if segment.hasUnclosedQuote { return .deny("命令中有未闭合的引号，请补全后再提交。") }
            let privileged = ["sudo", "su", "doas", "ssh", "scp", "passwd"].contains(executable) ||
                executable == "rsync" && args.contains(where: { $0.contains(":") }) ||
                ["chmod", "chown"].contains(executable) && recursive ||
                executable == "rm" && recursive && (segment.hasExpansionOrSubshell || args.contains(where: { $0.hasPrefix("/") })) ||
                executable == "kill" && args.contains("-1") && args.contains(where: { ["-9", "-KILL", "SIGKILL"].contains($0) })
            guard !privileged, !segment.requiresReview, !segment.hasAssignments, !segment.hasExpansionOrSubshell else {
                automatic = false; continue
            }
            let readConnector = segment.connector == nil || segment.connector == "|" || segment.connector == "&&"
            if path == executable, AgentQueryPolicy.allows(segment.argv, hasPipeInput: piped) || batchTop {
                if readConnector && !segment.hasWriteRedirection || permission == .full && !readOnlyAutomation { continue }
            }
            if !readOnlyAutomation {
                if permission == .full && developmentCommands.contains(executable) { continue }
                if readConnector, !segment.hasWriteRedirection, path == executable, sessionAllowlist.contains(executable),
                   prefixCommands.contains(executable) { continue }
            }
            automatic = false
        }
        if let interactive {
            return .rejectInteractive("终端不支持交互程序 '\(interactive)'。读取文件可用 cat/head/tail，Git 输出可加 --no-pager，进程查看可用 ps 或 top -l 1。")
        }
        return automatic ? .automatic : .approve
    }

    private static let prefixCommands: Set<String> = ["pytest", "cargo", "npm", "pnpm", "yarn", "go", "swift", "make", "cmake"]
    private static let developmentCommands = prefixCommands.union(["printf", "echo", "cd", "git", "python", "python3",
        "node", "bash", "sh", "zsh", "mkdir", "cp", "mv", "touch", "rm", "docker", "podman", "kubectl", "curl"])
    public static func suggestedPrefix(_ command: String) -> String? {
        guard let segments = try? AgentShellLexer.scan(command), segments.count == 1, let segment = segments.first,
              let name = segment.argv.first, prefixCommands.contains(name), segment.connector == nil,
              !segment.hasWriteRedirection, !segment.hasExpansionOrSubshell, !segment.hasAssignments,
              !segment.hasUnclosedQuote, !segment.requiresReview else { return nil }
        return name
    }

    private static func catastrophicTarget(_ argument: String) -> Bool {
        let components = argument.split(separator: "/")
        let rootOrHome = argument.hasPrefix("/") || ["~", "$HOME", "${HOME}"].contains(components.first.map(String.init))
        let path = argument.hasPrefix("/") ? components[...] : components.dropFirst()
        return components.contains("..") || rootOrHome && path.allSatisfy { $0 == "." || $0 == "*" }
    }

    public static func quote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    public static func integration(token: String) -> String {
        // Authorization includes confirmation of an idle shell. Install once in the
        // current process; never write startup files or replace existing prompt hooks.
        AgentShellIntegration.bootstrap(token: token)
    }
    public static func integrationPayload(token: String) -> String { AgentShellIntegration.payload(token: token) }
    public static func execution(command: String) -> String {
        // A multiline submission must reach one prompt boundary, while retaining
        // current-shell changes such as cd and variables. Single lines stay verbatim.
        command.contains("\n") ? "{\n\(command)\n}\n" : command + "\n"
    }
}
