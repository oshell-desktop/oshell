// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CryptoKit
import OShellCore

/// Main-thread owner of grants, write leases and approval snapshots. Disk and socket work are off-thread.
final class AgentCoordinator {
    static let shared = AgentCoordinator()
    static let changed = Notification.Name("OShellAgentChanged")
    struct Client: Codable { let id: UUID; let name: String; let tokenDigest: Data }
    final class PaneAgentRuntime {
        weak var pane: TerminalPane?
        let generation: UUID, audit: AgentAudit, owner: ObjectIdentifier
        let clientScope: UUID?
        var token = UUID().uuidString, integrated = false, integrationPending = false
        var integrationInputSent = false, integrationNextFrame = 0
        var integrationFrames = [Data]()
        var currentOperation: UUID?, humanCommandPending = false
        var hostContext: Int
        var allowlist = Set<String>()
        init(pane: TerminalPane, workspace: WorkspaceController, audit: AgentAudit) {
            self.pane = pane; generation = pane.agentGeneration; self.audit = audit
            hostContext = pane.agentHostContext; owner = ObjectIdentifier(workspace)
            clientScope = workspace.agentAuthorization.clientID
        }
    }
    final class Operation {
        let id = UUID(), client: UUID, paneID: UUID, generation: UUID, command: String, key: UUID, audit: AgentAudit
        let permission: AgentPermission, decision: AgentCommandDecision, created = Date()
        var shellToken = "", state = "preparing", exitCode: Int?, started = false, sent = false
        var submission: ((AgentResponse) -> Void)?
        init(runtime: PaneAgentRuntime, pane: TerminalPane, client: UUID, command: String, key: UUID,
             permission: AgentPermission, decision: AgentCommandDecision) {
            self.client = client; paneID = pane.id; generation = runtime.generation; audit = runtime.audit
            self.command = command; self.key = key; self.permission = permission; self.decision = decision
        }
        var value: AgentValue {
            .object(["session_id": .string(paneID.uuidString), "operation_id": .string(id.uuidString), "state": .string(state),
                     "exit_code": exitCode.map(AgentValue.number) ?? .null, "approval": approval,
                     "busy_reason": state == "busy" ? .string("请先回到空闲 Bash/Zsh 提示符。") : .null])
        }
        var approval: AgentValue {
            state == "pending_approval" ? .object(["permission": .string(permission.rawValue), "reason": .string(permission == .ask ? "permission_requires_approval" : "outside_automatic_policy")]) : .null
        }
        func submitted(_ response: AgentResponse? = nil) {
            let callback = submission; submission = nil; callback?(response ?? .init(result: value))
        }
    }
    private(set) var clients = [Client](), grants = [UUID: PaneAgentRuntime](), operations = [UUID: Operation]()
    private var identities = [UUID: UUID]()
    private var server: AgentServer?
    private var housekeeping: Timer?
    private var outputReaders = [(UUID, AgentOutputCursor)]() // Accessed only by disk; at most eight open readers.
    private var textReaders = [(UUID, AgentTextOutputCursor)]() // Separate view cache, also bounded to eight.
    private let diskSlots = DispatchSemaphore(value: 8)
    private let disk = DispatchQueue(label: "OShell.agent.output", qos: .userInitiated)
    private static let activeStates: Set<String> = ["preparing", "persisting_intent", "sent", "running", "finishing"]
    private struct ReadOptions {
        let cursor: Int, limit: Int, waitMS: Int, completion: Bool, approval: Bool, text: Bool
        let tailLines: Int?, contains: String?
        var query: Bool { tailLines != nil || contains != nil }
        init(_ args: AgentValue, execution: Bool = false) throws {
            cursor = args["cursor"].number ?? 0; limit = args["limit"].number ?? 16_384
            waitMS = args["wait_ms"].number ?? (execution ? 10000 : 5000)
            let view = args["view"].string ?? "text"
            text = view == "text"; tailLines = args["tail_lines"].number; contains = args["contains"].string
            let waitFor = args["wait_for"].string ?? "completion"
            guard cursor >= 0, (1...65_536).contains(limit), (0...30_000).contains(waitMS),
                  ["output", "completion", "approval"].contains(waitFor),
                  ["raw", "text"].contains(view), args["format"] == .null,
                  (tailLines == nil || (1...1000).contains(tailLines!)), (contains == nil || !contains!.isEmpty && contains!.utf8.count <= 256),
                  text || (tailLines == nil && contains == nil),
                  args["tail_lines"] == .null || tailLines != nil, args["contains"] == .null || contains != nil,
                  ["cursor", "limit", "wait_ms"].allSatisfy({ args[$0] == .null || args[$0].number != nil }),
                  ["wait_for", "view"].allSatisfy({ args[$0] == .null || args[$0].string != nil }) else { throw ModelError.invalid("无效的读取参数：wait_ms 0–30000、limit 1–65536；tail_lines 1–1000，contains 1–256 字节。") }
            completion = waitFor == "completion"; approval = waitFor == "approval"
        }
    }
    private final class ReadWait {
        let id = UUID(), connection: UUID, operation: Operation, grant: PaneAgentRuntime, options: ReadOptions
        let deadline: TimeInterval, done: (AgentResponse) -> Void
        var timeout: DispatchWorkItem?, reading = false, sequence = -1, state = ""
        init(connection: UUID, operation: Operation, grant: PaneAgentRuntime, options: ReadOptions, done: @escaping (AgentResponse) -> Void) {
            self.connection = connection; self.operation = operation; self.grant = grant; self.options = options; self.done = done
            deadline = ProcessInfo.processInfo.systemUptime + Double(options.waitMS) / 1000
        }
    }
    private var readWaits = [UUID: ReadWait]()
    private func wakeReads() { for read in Array(readWaits.values) { attemptRead(read) } }
    private func finishRead(_ read: ReadWait, _ response: AgentResponse) {
        guard readWaits.removeValue(forKey: read.id) != nil else { return }
        read.timeout?.cancel(); read.timeout = nil; read.done(response)
    }
    private func attemptRead(_ read: ReadWait) {
        guard readWaits[read.id] === read, !read.reading else { return }
        let operation = read.operation, grant = read.grant, options = read.options
        guard accessible(operation, runtime: grant),
              grant.pane?.agentEligible == true, grant.pane?.agentGeneration == operation.generation,
              grant.pane?.agentSensitiveObservationBlocked != true else { finishRead(read, .init(error: "操作授权已改变或正在敏感输入，暂不提供终端内容。")); return }
        let expired = ProcessInfo.processInfo.systemUptime >= read.deadline
        let active = Self.activeStates.contains(operation.state)
        if options.approval && operation.state == "pending_approval" && !expired { return }
        if options.completion && active && !expired { return }
        let watermark = operation.audit.durableSequence, status = operation.value, approval = operation.approval
        if !options.approval && !expired && active && read.sequence == watermark && read.state == operation.state { return }
        guard diskSlots.wait(timeout: .now()) == .success else { finishRead(read, .init(error: "审计读取繁忙，请稍后重试。")); return }
        read.reading = true; read.sequence = watermark; read.state = operation.state
        let diskSlots = self.diskSlots
        disk.async {
            defer { diskSlots.signal() }
            do {
                let output: Data, more: Bool, nextCursor: Int
                var viewFields = [String: AgentValue]()
                if options.text {
                    let reader: AgentTextOutputCursor
                    if let index = self.textReaders.firstIndex(where: { $0.0 == operation.id && $0.1.position == options.cursor }) {
                        let entry = self.textReaders.remove(at: index); self.textReaders.append(entry); reader = entry.1
                    } else {
                        self.textReaders.removeAll { $0.0 == operation.id }
                        let key = try AgentAudit.key(directory: AgentPrivateStore.root, create: false)
                        reader = try AgentTextOutputCursor(url: operation.audit.url, key: key, operation: operation.id, token: operation.shellToken, start: options.cursor, watermark: watermark)
                        self.textReaders.append((operation.id, reader)); if self.textReaders.count > 8 { self.textReaders.removeFirst() }
                    }
                    if options.query {
                        // Bounded work per request; tail/keyword results describe the recent
                        // 128 KiB up to next_cursor. has_more means continue scanning first.
                        for _ in 0..<16 {
                            let before = reader.position
                            _ = try reader.read(limit: 65_536, watermark: watermark)
                            if reader.position == before { break }
                        }
                        let selection = reader.select(lines: options.tailLines ?? 100, contains: options.contains, limit: options.limit)
                        output = selection.data
                        viewFields["truncated"] = .bool(selection.truncated)
                        viewFields["text_lossy"] = .bool(selection.lossy)
                        viewFields["window_bytes"] = .number(AgentTextWindow.capacity)
                    } else { output = try reader.read(limit: options.limit, watermark: watermark) }
                    more = try reader.hasMore(watermark: watermark); nextCursor = reader.position
                    viewFields["view"] = .string("text"); viewFields["cursor_unit"] = .string("raw_bytes")
                    viewFields["body_started"] = .bool(reader.started); viewFields["body_ended"] = .bool(reader.ended)
                } else {
                    let reader: AgentOutputCursor
                    if let index = self.outputReaders.firstIndex(where: { $0.0 == operation.id && $0.1.position == options.cursor }) {
                        let entry = self.outputReaders.remove(at: index); self.outputReaders.append(entry); reader = entry.1
                    } else {
                        self.outputReaders.removeAll { $0.0 == operation.id }
                        let key = try AgentAudit.key(directory: AgentPrivateStore.root, create: false)
                        reader = try AgentOutputCursor(url: operation.audit.url, key: key, operation: operation.id, start: options.cursor)
                        self.outputReaders.append((operation.id, reader)); if self.outputReaders.count > 8 { self.outputReaders.removeFirst() }
                    }
                    output = try reader.read(limit: options.limit, watermark: watermark)
                    more = try reader.hasMore(watermark: watermark)
                    nextCursor = options.cursor + output.count
                }
                let encodedOutput = AgentOutputEncoding.compact(output)
                DispatchQueue.main.async {
                    read.reading = false
                    guard self.readWaits[read.id] === read else { return }
                    guard self.accessible(operation, runtime: grant),
                          grant.pane?.agentSensitiveObservationBlocked != true else { self.finishRead(read, .init(error: "读取期间授权已撤销或进入敏感输入。")); return }
                    if output.isEmpty && nextCursor == options.cursor && active && !options.approval && ProcessInfo.processInfo.systemUptime < read.deadline {
                        self.attemptRead(read); return
                    }
                    // A state transition during the disk read must be reflected in a resumed wait.
                    if status != operation.value {
                        self.attemptRead(read); return
                    }
                    guard case .object(var fields) = status else { return }
                    fields.merge(viewFields) { _, new in new }
                    fields.merge(encodedOutput) { _, new in new }
                    fields["view"] = .string(options.text ? "text" : "raw")
                    fields["next_cursor"] = .number(nextCursor); fields["approval"] = approval
                    fields["has_more"] = .bool(more); fields["completed"] = .bool(operation.state == "completed")
                    fields["next_action"] = .string(operation.state == "pending_approval" ? "approve_in_oshell" :
                        (active || more ? "read_more" : (operation.state == "completed" || operation.state == "denied" || operation.state == "cancelled_before_send" ? "none" : "inspect_in_oshell")))
                    self.finishRead(read, .init(result: .object(fields)))
                }
            } catch AgentTextOutputCursor.CursorError.beyondOutput {
                DispatchQueue.main.async { self.finishRead(read, .init(error: "cursor 超出当前持久化输出，请使用先前返回的 next_cursor。")) }
            } catch { operation.audit.invalidate("审计读取失败：" + error.localizedDescription); DispatchQueue.main.async { self.finishRead(read, .init(error: "审计读取失败：" + error.localizedDescription)) } }
        }
    }
    private let registered = NSHashTable<WorkspaceController>.weakObjects()
    private var seenClients = Set<UUID>()
    private var topology = [UUID: UUID]()
    private(set) var message = "服务已关闭。"
    var enabled: Bool { server != nil }
    var socketPath: String { server?.path ?? "" }
    var workspaces: [WorkspaceController] { registered.allObjects.filter(\.isSecurityUnlocked) }
    private init() {}

    func register(_ workspace: WorkspaceController) {
        registered.add(workspace)
        if UserDefaults.standard.bool(forKey: "OShell.mcp.serviceEnabled") {
            do { try enable() } catch { message = error.localizedDescription }
        }
    }
    func unregister(_ workspace: WorkspaceController) {
        registered.remove(workspace); workspace.agentAuthorization = .init()
        refreshConnections()
    }
    func workspace(for id: UUID) -> WorkspaceController? {
        workspaces.first { $0.inputPanes.contains { $0.id == id } }
    }
    func authorized(_ pane: TerminalPane) -> WorkspaceController? {
        guard enabled, let workspace = workspace(for: pane.id),
              workspace.agentAuthorization.panes(in: workspace).contains(where: { $0 === pane }) else { return nil }
        return workspace
    }
    func permission(_ pane: TerminalPane, in workspace: WorkspaceController) -> AgentPermission {
        workspace.agentAuthorization.permissionOverrides[pane.id] ?? workspace.agentAuthorization.defaultPermission
    }
    func current(_ id: UUID) -> Operation? { grants[id]?.currentOperation.flatMap { operations[$0] } }
    func locksInput(_ id: UUID) -> Bool {
        guard let runtime = grants[id], workspace(for: id)?.agentAuthorization.pauses[id] == nil else { return false }
        return runtime.integrationPending || current(id).map { $0.sent && $0.state != "finishing" } == true
    }
    func clientName(_ id: UUID?) -> String? { clients.first { $0.id == id }?.name }
    func connectionStatus(_ client: UUID?) -> String {
        AgentRecoveryGuidance.status(serviceEnabled: enabled, paired: client != nil,
            connected: client.map { identities.values.contains($0) } ?? false, previouslyConnected: client.map { seenClients.contains($0) } ?? false)
    }
    func notify() {
        wakeReads()
        for workspace in workspaces {
            workspace.inputPanes.forEach { $0.refreshAgentControlStatus() }
            workspace.refreshAgentIndicators()
        }
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
    func enable() throws {
        guard !enabled else { return }
        clients = try AgentPrivateStore.read("clients.bin", as: [Client].self) ?? []
        let server = try AgentServer(root: AgentPrivateStore.root)
        server.request = { [weak self] connection, request, done in self?.handle(connection, request, done: done) }
        server.disconnected = { [weak self] in self?.disconnect($0) }
        self.server = server; message = "服务已开启。"
        UserDefaults.standard.set(true, forKey: "OShell.mcp.serviceEnabled")
        housekeeping = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshConnections() }
        notify()
    }
    func disable(remember: Bool = true) {
        for workspace in workspaces { workspace.agentAuthorization = .init() }
        for id in Array(grants.keys) { retire(id, reason: "服务关闭") }
        server?.stop(); server = nil; housekeeping?.invalidate(); housekeeping = nil; identities.removeAll()
        if remember { UserDefaults.standard.set(false, forKey: "OShell.mcp.serviceEnabled") }
        topology.removeAll(); message = "服务已关闭。"; notify()
    }
    func pair(name: String) throws -> String {
        try enable()
        guard clients.count < 32 else { throw ModelError.invalid("最多配对 32 个客户端。") }
        return try saveCredential(id: UUID(), name: name)
    }
    func resetCredential(_ id: UUID) throws -> String {
        guard enabled, let name = clientName(id) else { throw ModelError.invalid("客户端不存在。") }
        return try saveCredential(id: id, name: name)
    }
    private func saveCredential(id: UUID, name: String) throws -> String {
        let token = UUID().uuidString + UUID().uuidString
        let client = Client(id: id, name: String(name.prefix(80)), tokenDigest: Data(SHA256.hash(data: Data(token.utf8))))
        let next = clients.filter { $0.id != id } + [client]
        try AgentPrivateStore.write(next, name: "clients.bin"); clients = next
        invalidateClient(id); notify(); return token
    }
    private func invalidateClient(_ id: UUID) {
        identities = identities.filter { $0.value != id }
        for read in Array(readWaits.values) where read.operation.client == id { finishRead(read, .init(error: "配对凭据已变更。")) }
        for runtime in Array(grants.values) {
            if let pane = runtime.pane, current(pane.id)?.client == id { takeover(pane.id, reason: "客户端凭据已变更", interrupt: false) }
        }
    }
    func unpair(_ id: UUID) throws {
        let next = clients.filter { $0.id != id }
        try AgentPrivateStore.write(next, name: "clients.bin"); clients = next; invalidateClient(id)
        for workspace in workspaces where workspace.agentAuthorization.clientID == id || next.isEmpty { workspace.agentAuthorization = .init() }
        refreshConnections(); notify()
    }
    func refreshConnections() {
        let panes = workspaces.flatMap { $0.agentAuthorization.panes(in: $0) }
        let next = Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0.agentGeneration) })
        for (id, runtime) in grants {
            guard let pane = runtime.pane, next[id] == runtime.generation, let workspace = authorized(pane),
                  runtime.owner == ObjectIdentifier(workspace), runtime.clientScope == workspace.agentAuthorization.clientID else {
                let changedGeneration = runtime.pane.map { $0.agentGeneration != runtime.generation } ?? false
                retire(id, reason: changedGeneration ? "切换新连接代次" : "连接或授权范围已改变")
                if changedGeneration, let pane = runtime.pane, pane.agentAudit === runtime.audit {
                    runtime.audit.finish(reason: "切换新连接代次")
                    pane.agentAudit = nil; pane.agentAuditGeneration = nil
                    workspace(for: id)?.agentAuthorization.pauses[id] = nil
                }
                continue
            }
        }
        if topology != next { topology = next; notify() }
    }
    func disconnect(_ connection: UUID) {
        for read in Array(readWaits.values) where read.connection == connection { finishRead(read, .init(error: "读取通道已关闭。")) }
        if identities.removeValue(forKey: connection) != nil { notify() }
    }
    func setPermission(_ permission: AgentPermission, pane id: UUID) {
        guard let workspace = workspace(for: id) else { return }
        workspace.agentAuthorization.permissionOverrides[id] = permission
        if grants[id]?.integrationPending == true { takeover(id, reason: "准备期间权限变更", interrupt: false) }
        else if let op = current(id), !op.sent { cancel(op, reason: "权限变更") }
        grants[id]?.allowlist.removeAll()
        grants[id]?.audit.append(.init(kind: "permission", fields: ["permission": .string(permission.rawValue)])); notify()
    }
    func revoke(_ id: UUID, reason: String = "用户移出授权") {
        if let workspace = workspace(for: id) {
            workspace.agentAuthorization.excludedPaneIDs.insert(id)
            workspace.agentAuthorization.extraGrantedPaneIDs.remove(id)
            let authorization = workspace.agentAuthorization
            if authorization.scope == .current || authorization.scope == .selected {
                let targets = authorization.scope == .current ? Set([authorization.anchoredPaneID].compactMap { $0 }) : authorization.selectedPaneIDs
                if targets.union(authorization.extraGrantedPaneIDs).isSubset(of: authorization.excludedPaneIDs) {
                    workspace.agentAuthorization.active = false
                    workspace.agentAuthorization.excludedPaneIDs.removeAll()
                    workspace.agentAuthorization.permissionOverrides.removeAll()
                }
            }
            workspace.agentAuthorization.pauses[id] = nil
        }
        retire(id, reason: reason); notify()
    }
    func retire(_ id: UUID, reason: String) {
        guard let runtime = grants[id] else { return }
        if runtime.integrationPending && runtime.integrationInputSent && runtime.pane?.agentGeneration == runtime.generation { runtime.pane?.agentSend(Data([3]), kind: "integration_cancel") }
        runtime.pane?.finishAgentIntegrationEcho()
        if let op = current(id) { cancel(op, reason: reason) }
        runtime.pane?.agentOperation = nil
        runtime.audit.append(.init(kind: "revoke", fields: ["reason": .string(reason)]))
        grants[id] = nil
        let ids = Set(operations.values.filter { $0.paneID == id }.map(\.id))
        operations = operations.filter { !ids.contains($0.key) }
        disk.async { self.outputReaders.removeAll { ids.contains($0.0) }; self.textReaders.removeAll { ids.contains($0.0) } }
        wakeReads()
    }
    func endRecording(_ pane: TerminalPane) {
        revoke(pane.id, reason: "用户结束存档"); pane.outputPausedForAudit = false
        pane.agentAudit?.finish(reason: "用户结束存档"); pane.agentAudit = nil; notify()
    }
    private func ensureRuntime(_ pane: TerminalPane, workspace: WorkspaceController, client: UUID) throws -> PaneAgentRuntime {
        if let runtime = grants[pane.id], runtime.generation == pane.agentGeneration { return runtime }
        let audit: AgentAudit
        if let existing = pane.agentAudit, pane.agentAuditGeneration == pane.agentGeneration, existing.error == nil {
            audit = existing
        } else {
            pane.agentAudit?.finish(reason: "切换新连接代次")
            audit = try AgentAudit(directory: AgentPrivateStore.root, metadata: ["client": .string(client.uuidString),
                "client_name": .string(clientName(client) ?? ""), "session": .string(pane.id.uuidString),
                "generation": .string(pane.agentGeneration.uuidString), "title": .string(pane.title),
                "cols": .number(pane.terminal.getTerminal().cols), "rows": .number(pane.terminal.getTerminal().rows),
                "screen": .string(pane.agentSensitiveObservationBlocked ? "" : pane.agentBaseline())])
            pane.agentAudit = audit; pane.agentAuditGeneration = pane.agentGeneration
        }
        let runtime = PaneAgentRuntime(pane: pane, workspace: workspace, audit: audit); grants[pane.id] = runtime
        audit.onFailure = { [weak self, weak audit, weak pane] text in DispatchQueue.main.async {
            guard let self, let pane, let audit, pane.agentAudit === audit else { return }
            self.message = text; pane.outputPausedForAudit = false; self.takeover(pane.id, reason: text, interrupt: false)
        } }
        audit.onDrain = { [weak pane, weak audit] in DispatchQueue.main.async {
            guard let pane, let audit, pane.agentAudit === audit, audit.pendingBytes < 131_072 else { return }; pane.outputPausedForAudit = false
        } }
        audit.onCommit = { [weak self] in DispatchQueue.main.async { self?.wakeReads() } }
        audit.append(.init(kind: "grant", fields: ["permission": .string(permission(pane, in: workspace).rawValue),
            "client": .string(client.uuidString)]))
        return runtime
    }
    private func accessible(_ op: Operation, runtime: PaneAgentRuntime) -> Bool {
        guard operations[op.id] === op, grants[op.paneID] === runtime, let pane = runtime.pane,
              pane.agentGeneration == op.generation, let ws = authorized(pane), clients.contains(where: { $0.id == op.client }) else { return false }
        return runtime.owner == ObjectIdentifier(ws) && (ws.agentAuthorization.clientID == nil || ws.agentAuthorization.clientID == op.client)
    }
    private func cancel(_ op: Operation, reason: String) {
        op.state = op.sent ? "paused" : "cancelled_before_send"
        if let runtime = grants[op.paneID], runtime.currentOperation == op.id {
            runtime.currentOperation = nil; runtime.pane?.agentOperation = nil
            if op.sent { runtime.humanCommandPending = true }
        }
        op.audit.append(.init(kind: op.state, fields: ["operation": .string(op.id.uuidString), "reason": .string(reason)]))
        op.submitted()
    }
    func takeover(_ id: UUID, reason: String, interrupt: Bool, humanInterrupt: Bool = false) {
        guard let workspace = workspace(for: id) else { return }
        workspace.agentAuthorization.pauses[id] = reason
        if let runtime = grants[id], let pane = runtime.pane {
            if !humanInterrupt && (runtime.integrationPending && runtime.integrationInputSent || interrupt && current(id)?.sent == true) {
                pane.agentSend(Data([3]), kind: "interrupt")
            }
            if runtime.integrationPending { runtime.integrated = false }
            runtime.integrationPending = false; runtime.integrationFrames.removeAll(); pane.finishAgentIntegrationEcho()
            if let op = current(id) { cancel(op, reason: reason) }
            runtime.audit.append(.init(kind: "takeover", fields: ["reason": .string(reason), "interrupt_requested": .bool(interrupt || humanInterrupt)]))
        }
        notify()
    }
    private func shellIsIdle(_ pane: TerminalPane, runtime: PaneAgentRuntime?) -> Bool {
        guard pane.agentCanInitialize, runtime?.humanCommandPending != true else { return false }
        if runtime?.integrated == true, runtime?.hostContext == pane.agentHostContext { return true }
        return pane.agentHasVisiblePrompt
    }
    func resume(_ pane: TerminalPane) throws {
        guard let workspace = authorized(pane), shellIsIdle(pane, runtime: grants[pane.id]),
              pane.agentAudit?.error == nil else { throw ModelError.invalid("请先回到空闲提示符，再继续自动执行。") }
        workspace.agentAuthorization.pauses[pane.id] = nil
        pane.agentSensitiveObservationBlocked = false
        pane.agentRedactingAuthenticationInput = false
        notify()
    }
    func consumeHuman(_ bytes: [UInt8], pane: TerminalPane) -> Bool {
        guard locksInput(pane.id) else { return false }
        if bytes == [3] { takeover(pane.id, reason: "已按 Ctrl+C 中断并暂停自动执行", interrupt: false, humanInterrupt: true); return false }
        grants[pane.id]?.audit.append(.init(kind: "human_input_blocked", fields: ["byte_count": .number(bytes.count)]))
        if bytes == [27] {
            let now = ProcessInfo.processInfo.systemUptime
            if now - pane.agentLastEscape < 0.6 { takeover(pane.id, reason: "已暂停 Agent 自动执行", interrupt: false); pane.agentLastEscape = 0; return true }
            pane.agentLastEscape = now
        } else { pane.agentLastEscape = 0 }
        pane.agentControlLabel.stringValue = "命令执行中，键盘已锁定 · 按 Ctrl+C 中断接管，或双击 Esc 暂停"
        return true
    }
    private func prepare(_ op: Operation, runtime: PaneAgentRuntime, deadline: TimeInterval) {
        guard runtime.currentOperation == op.id, let pane = runtime.pane, accessible(op, runtime: runtime),
              let workspace = authorized(pane), pauseReason(pane, in: workspace) == nil,
              op.permission == permission(pane, in: workspace), runtime.audit.error == nil else {
            if runtime.currentOperation == op.id { cancel(op, reason: "授权或连接已变化"); notify() }; return
        }
        if !shellIsIdle(pane, runtime: runtime) {
            if ProcessInfo.processInfo.systemUptime < deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak op] in
                    if let op { self?.prepare(op, runtime: runtime, deadline: deadline) }
                }
            } else {
                op.state = "busy"; runtime.currentOperation = nil; op.submitted(); notify()
            }
            return
        }
        if runtime.hostContext != pane.agentHostContext { runtime.integrated = false }
        if runtime.integrated { decide(op, runtime: runtime); return }
        let token = UUID().uuidString
        runtime.token = token; runtime.integrationPending = true; runtime.integrationInputSent = false
        runtime.integrationNextFrame = 0; runtime.hostContext = pane.agentHostContext
        runtime.integrationFrames = AgentCommandPolicy.integrationPayload(token: token).split(separator: "\n").map { Data(($0 + "\n").utf8) }
        let input = Data(AgentCommandPolicy.integration(token: token).utf8)
        runtime.audit.append(.init(kind: "integration_authorized", fields: ["generation": .string(runtime.generation.uuidString)], bytes: input)) { [weak self] ok in DispatchQueue.main.async {
            guard let self, ok, runtime.integrationPending, runtime.token == token, self.accessible(op, runtime: runtime),
                  runtime.currentOperation == op.id, self.shellIsIdle(pane, runtime: runtime), runtime.hostContext == pane.agentHostContext else { return }
            runtime.integrationInputSent = true
            pane.agentIntegrationEcho = AgentIntegrationEcho(command: String(decoding: input.dropLast(), as: UTF8.self))
            pane.agentSend(input, kind: "integration")
        } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak runtime] in
            guard let runtime, runtime.token == token, runtime.integrationPending, self?.grants[pane.id] === runtime else { return }
            self?.takeover(pane.id, reason: "Shell 准备超时", interrupt: false)
        }
        notify()
    }
    func shellEvent(_ text: String, pane: TerminalPane) {
        guard let rt = grants[pane.id], rt.generation == pane.agentGeneration, authorized(pane) != nil else { return }
        let parts = text.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, parts[0] == "OSHELL", parts[1] == rt.token else { return }
        let op = current(pane.id)
        switch parts[2] {
        case "load" where parts.count == 4 && rt.integrationPending && rt.integrationInputSent:
            guard let op, rt.hostContext == pane.agentHostContext, let index = Int(parts[3]), index == rt.integrationNextFrame,
                  rt.integrationFrames.indices.contains(index) else { return }
            rt.integrationNextFrame += 1
            let payload = rt.integrationFrames[index], token = rt.token
            rt.audit.append(.init(kind: "integration_payload", fields: ["frame": .number(index)], bytes: payload)) { [weak self] ok in DispatchQueue.main.async {
                guard let self, ok, rt.integrationPending, rt.currentOperation == op.id, self.accessible(op, runtime: rt),
                      rt.token == token, rt.hostContext == pane.agentHostContext else { return }
                pane.agentSend(payload, kind: "integration")
            } }
        case "unsupported" where rt.integrationPending:
            takeover(pane.id, reason: "Shell 或现有钩子不支持自动接入", interrupt: false)
        case "ready" where rt.integrationPending && rt.integrationInputSent:
            guard let op, rt.hostContext == pane.agentHostContext else { return }
            pane.finishAgentIntegrationEcho(); rt.integrationFrames.removeAll()
            rt.integrationPending = false; rt.integrated = true; rt.humanCommandPending = false
            rt.audit.append(.init(kind: "integration_ready")); decide(op, runtime: rt)
        case "start" where parts.count == 3:
            guard let op, op.sent, !op.started else { rt.humanCommandPending = true; return }
            op.started = true; op.state = "running"; op.audit.append(.init(kind: "command_start", fields: ["operation": .string(op.id.uuidString)])); notify()
        case "end" where parts.count == 4:
            guard let code = Int(parts[3]), (0...255).contains(code) else { return }
            rt.humanCommandPending = false
            guard let op, op.sent, op.started, op.state != "finishing" else { return }
            op.exitCode = code; op.state = "finishing"; pane.agentOperation = nil
            rt.audit.append(.init(kind: "command_end", fields: ["operation": .string(op.id.uuidString), "exit_code": .number(code)])) { [weak self] ok in DispatchQueue.main.async {
                guard self?.grants[pane.id] === rt, rt.currentOperation == op.id else { return }
                op.state = ok ? "completed" : "audit_failed"; rt.currentOperation = nil; self?.notify()
            } }
        default: break
        }
    }
    func observeTerminal(_ pane: TerminalPane) {
        guard let rt = grants[pane.id] else { return }
        if rt.hostContext != pane.agentHostContext {
            rt.integrated = false; rt.allowlist.removeAll(); rt.humanCommandPending = false
            if rt.currentOperation != nil { takeover(pane.id, reason: "主机上下文改变", interrupt: false) }
            rt.hostContext = pane.agentHostContext
        } else if current(pane.id)?.sent == true {
            let model = pane.terminal.getTerminal()
            if RemoteHostIdentity.isAuthenticationPrompt(model.getCursorLineText()) {
                pane.agentRedactingAuthenticationInput = true
                pane.protectSensitiveInput()
            } else if model.isCurrentBufferAlternate {
                takeover(pane.id, reason: "交互界面，等待人工处理", interrupt: false)
            }
        }
    }
    func outputFields(_ pane: TerminalPane) -> [String: AgentValue] {
        guard let id = pane.agentOperation else { return [:] }
        return ["operation": .string(id.uuidString)]
    }
    private func decide(_ op: Operation, runtime: PaneAgentRuntime) {
        op.shellToken = runtime.token
        if op.decision == .automatic { execute(op, authority: "policy") }
        else { op.state = "pending_approval"; notify() }
        op.submitted()
    }
    func approve(_ id: UUID, allow: Bool, allowPrefix: Bool = false) {
        guard let op = operations[id], op.state == "pending_approval", let rt = grants[op.paneID], accessible(op, runtime: rt), let pane = rt.pane else { return }
        if !allow {
            op.state = "denied"; rt.currentOperation = nil; op.audit.append(.init(kind: "denied", fields: ["operation": .string(id.uuidString)])); notify(); return
        }
        let prefix = allowPrefix && !pane.agentReadOnlyAutomation && op.permission != .ask ? AgentCommandPolicy.suggestedPrefix(op.command) : nil
        execute(op, authority: "user", prefix: prefix)
    }
    private func canSend(_ op: Operation, runtime: PaneAgentRuntime, pane: TerminalPane) -> Bool {
        guard accessible(op, runtime: runtime), runtime.currentOperation == op.id, runtime.integrated, runtime.token == op.shellToken,
              runtime.hostContext == pane.agentHostContext, pane.agentCanInitialize, !runtime.humanCommandPending,
              let ws = authorized(pane), pauseReason(pane, in: ws) == nil, op.permission == permission(pane, in: ws) else { return false }
        return runtime.audit.error == nil
    }
    private func execute(_ op: Operation, authority: String, prefix: String? = nil) {
        guard let rt = grants[op.paneID], let pane = rt.pane, canSend(op, runtime: rt, pane: pane) else {
            cancel(op, reason: "终端或授权状态已改变"); notify(); return
        }
        op.state = "persisting_intent"
        let fields: [String: AgentValue] = ["operation": .string(op.id.uuidString), "client": .string(op.client.uuidString), "command": .string(op.command)]
        rt.audit.append(.init(kind: "approval", fields: fields.merging(["authority": .string(authority)]) { _, new in new }))
        rt.audit.append(.init(kind: "execution_intent", fields: fields)) { [weak self] ok in DispatchQueue.main.async {
            guard let self, op.state == "persisting_intent" else { return }
            guard ok, self.canSend(op, runtime: rt, pane: pane) else { self.cancel(op, reason: "终端或授权状态已改变"); self.notify(); return }
            if let prefix { rt.allowlist.insert(prefix) }
            op.state = "sent"; op.sent = true; pane.agentOperation = op.id
            pane.agentSend(Data(AgentCommandPolicy.execution(command: op.command).utf8), kind: "agent"); self.notify()
            for (timeout, status) in [(30, "sent"), (1800, "running")] {
                DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(timeout)) { [weak self, weak op] in
                    guard let self, let op, op.state == status, self.current(op.paneID) === op else { return }
                    self.takeover(op.paneID, reason: status == "sent" ? "30 秒内未收到命令开始标记" : "命令超过 30 分钟", interrupt: false)
                }
            }
        } }; notify()
    }
    func pauseReason(_ pane: TerminalPane, in workspace: WorkspaceController) -> String? {
        pane.agentSensitiveObservationBlocked ? "敏感输入保护中" : workspace.agentAuthorization.pauses[pane.id]
    }
    func sessionState(_ pane: TerminalPane, workspace: WorkspaceController) -> String {
        if pauseReason(pane, in: workspace) != nil { return "paused" }
        if grants[pane.id]?.integrationPending == true { return "preparing_shell" }
        guard let op = current(pane.id) else { return "idle" }
        return op.state == "pending_approval" ? op.state : (op.state == "preparing" ? "preparing_shell" : "executing")
    }
    private func info(_ pane: TerminalPane, workspace: WorkspaceController, client: UUID) -> [String: AgentValue] {
        let state = sessionState(pane, workspace: workspace), op = current(pane.id)
        let busy = pauseReason(pane, in: workspace) ??
            (!shellIsIdle(pane, runtime: grants[pane.id]) ? "终端尚未回到空闲提示符" : (op != nil ? "已有在途操作" : nil))
        let profile = pane.profile
        return ["session_id": .string(pane.id.uuidString), "title": .string(pane.title), "profile_name": .string(profile.name),
                "kind": .string(profile.kind.rawValue), "host_label": .string(profile.kind == .local ? "local" : (profile.username.isEmpty ? "" : profile.username + "@") + profile.host + ":" + String(profile.port)),
                "window_title": .string(workspace.window?.title ?? ""), "group_title": .string(workspace.quickSendGroups.first { $0.panes.contains { $0 === pane } }?.title ?? ""),
                "is_active": .bool(workspace.selectedTab?.activePane === pane), "permission": .string(permission(pane, in: workspace).rawValue),
                "state": .string(state), "can_exec": .bool(state == "idle" && busy == nil && pane.agentAudit?.error == nil),
                "busy_reason": busy.map(AgentValue.string) ?? .null, "current_operation": op?.client == client ? op!.value : .null]
    }
    private func handle(_ connection: UUID, _ request: AgentRequest, done: @escaping (AgentResponse) -> Void) {
        do {
            refreshConnections()
            let digest = Data(SHA256.hash(data: Data(request.credential.utf8)))
            guard let client = clients.first(where: { $0.tokenDigest == digest }), identities[connection] == nil || identities[connection] == client.id else { throw ModelError.invalid("客户端未配对或凭据失效。") }
            if identities[connection] == nil { identities[connection] = client.id; seenClients.insert(client.id); notify() }
            let args = request.arguments
            guard case .object(let fields) = args else { throw ModelError.invalid("工具参数必须是对象。") }
            let targets = workspaces.filter { $0.agentAuthorization.clientID == nil || $0.agentAuthorization.clientID == client.id }.flatMap { workspace in
                workspace.agentAuthorization.panes(in: workspace).map { (workspace, $0) }
            }
            func validate(_ allowed: Set<String>) throws {
                guard Set(fields.keys).isSubset(of: allowed), !fields.values.contains(.null) else { throw ModelError.invalid("包含不支持的工具参数。") }
            }
            func resolve() throws -> (WorkspaceController, TerminalPane) {
                if let value = fields["session_id"] {
                    guard let id = value.string.flatMap(UUID.init(uuidString:)), let target = targets.first(where: { $0.1.id == id }) else { throw ModelError.invalid("会话不存在或未授权。") }
                    return target
                }
                guard targets.count == 1 else { throw ModelError.invalid(targets.isEmpty ? Self.emptyHint :
                    "请指定 session_id：" + targets.map { $0.1.id.uuidString + " " + $0.1.title }.joined(separator: "、")) }
                return targets[0]
            }
            func owned(_ value: AgentValue) throws -> (Operation, PaneAgentRuntime) {
                guard let id = value.string.flatMap(UUID.init(uuidString:)), let op = operations[id], op.client == client.id,
                      let rt = grants[op.paneID], accessible(op, runtime: rt), fields["session_id"] == nil ||
                      fields["session_id"]?.string.flatMap(UUID.init(uuidString:)) == op.paneID else { throw ModelError.invalid("操作不存在或未授权。") }
                return (op, rt)
            }
            switch request.tool {
            case "sessions_list":
                try validate([])
                done(.init(result: .object(["sessions": .array(targets.map { .object(info($0.1, workspace: $0.0, client: client.id)) }),
                    "hint": targets.isEmpty ? .string(Self.emptyHint) : .null])))
            case "session_exec":
                try validate(["command", "session_id", "request_id", "view", "wait_ms", "approval_wait_ms", "limit", "contains", "tail_lines"])
                let options = try ReadOptions(args, execution: true)
                guard let command = args["command"].string, let key = args["request_id"].string.flatMap(UUID.init(uuidString:)),
                      fields["approval_wait_ms"] == nil || args["approval_wait_ms"].number.map({ (0...120000).contains($0) }) == true else { throw ModelError.invalid("命令、请求 ID 或审批等待时间无效。") }
                let (ws, pane) = try resolve()
                if let prior = operations.values.first(where: { $0.key == key && $0.client == client.id }) {
                    guard prior.paneID == pane.id, prior.generation == pane.agentGeneration, prior.command == command else { throw ModelError.invalid("请求 ID 已绑定其他操作。") }
                    done(.init(result: prior.value)); return
                }
                guard pauseReason(pane, in: ws) == nil, current(pane.id) == nil else {
                    done(.init(result: .object(info(pane, workspace: ws, client: client.id).merging(["next_action": .string("inspect_in_oshell")]) { _, new in new }))); return
                }
                let rt = try ensureRuntime(pane, workspace: ws, client: client.id)
                let permission = permission(pane, in: ws)
                let decision = AgentCommandPolicy.decide(command, permission: permission, sessionAllowlist: rt.allowlist, readOnlyAutomation: pane.agentReadOnlyAutomation)
                switch decision {
                case .deny(let reason), .rejectInteractive(let reason):
                    rt.audit.append(.init(kind: "request_rejected", fields: ["reason": .string(reason), "client": .string(client.id.uuidString)])); throw ModelError.invalid(reason)
                default: break
                }
                if operations.count >= 1024 {
                    guard let oldest = operations.values.filter({ current($0.paneID) !== $0 && !readWaits.values.map(\.operation.id).contains($0.id) }).min(by: { $0.created < $1.created })
                    else { throw ModelError.invalid("在途操作达到上限。") }
                    operations[oldest.id] = nil
                }
                let op = Operation(runtime: rt, pane: pane, client: client.id, command: command, key: key, permission: permission, decision: decision)
                rt.currentOperation = op.id; operations[op.id] = op; op.submission = done
                rt.audit.append(.init(kind: "mcp_request", fields: ["tool": .string(request.tool), "operation": .string(op.id.uuidString), "client": .string(client.id.uuidString)]))
                prepare(op, runtime: rt, deadline: ProcessInfo.processInfo.systemUptime + Double(min(3000, options.waitMS)) / 1000)
            case "session_read":
                if let value = fields["operation_id"] {
                    try validate(["session_id", "operation_id", "view", "wait_ms", "wait_for", "cursor", "limit", "contains", "tail_lines"])
                    let (op, rt) = try owned(value), options = try ReadOptions(args)
                    let read = ReadWait(connection: connection, operation: op, grant: rt, options: options, done: done)
                    readWaits[read.id] = read
                    let timeout = DispatchWorkItem { [weak self, weak read] in if let read { self?.attemptRead(read) } }
                    read.timeout = timeout; DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(options.waitMS), execute: timeout)
                    attemptRead(read)
                } else {
                    try validate(["session_id", "include_screen"])
                    guard fields["session_id"] != nil, fields["include_screen"] == nil || args["include_screen"].bool != nil else { throw ModelError.invalid("请提供 session_id 或 operation_id；include_screen 必须是布尔值。") }
                    let (ws, pane) = try resolve()
                    var result = info(pane, workspace: ws, client: client.id)
                    if args["include_screen"].bool != false, !pane.agentSensitiveObservationBlocked {
                        let rt = try ensureRuntime(pane, workspace: ws, client: client.id)
                        guard rt.audit.append(.init(kind: "mcp_request", fields: ["tool": .string("session_read"), "client": .string(client.id.uuidString)])) else { throw ModelError.invalid("审计不可用。") }
                        result["screen"] = .string(pane.agentScreen())
                    }
                    done(.init(result: .object(result)))
                }
            case "session_stop":
                try validate(["session_id", "operation_id", "interrupt"])
                guard fields["interrupt"] == nil || args["interrupt"].bool != nil else { throw ModelError.invalid("interrupt 必须是布尔值。") }
                let op: Operation
                if let id = fields["operation_id"] { op = try owned(id).0 }
                else {
                    let matching = try (fields["session_id"] == nil ? targets : [resolve()]).compactMap { current($0.1.id) }.filter { $0.client == client.id }
                    guard matching.count == 1 else { throw ModelError.invalid("请指定一个在途操作。") }; op = matching[0]
                }
                if current(op.paneID) === op, op.state != "finishing" {
                    if op.sent || grants[op.paneID]?.integrationPending == true { takeover(op.paneID, reason: "客户端停止自动执行", interrupt: args["interrupt"].bool != false) }
                    else { cancel(op, reason: "客户端取消待发送命令"); notify() }
                }
                done(.init(result: op.value))
            default: throw ModelError.invalid("不支持的 Agent 工具。")
            }
        } catch { done(.init(error: error.localizedDescription)) }
    }
    private static let emptyHint = "No terminal sessions are currently authorized in OShell. Ask the user to grant access via the OShell MCP toolbar or tab context menu."
}
