// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CryptoKit
import OShellCore
import Security

/// Manages standalone oTerm.app installation and signed online updates from OShell.
final class LocalTerminalUpdate: NSObject {
    static let shared = LocalTerminalUpdate()
    static let stateDidChange = Notification.Name("OShell.localTerminalUpdateStateDidChange")

    private static let enabledKey = "OShell.updates.localTerminal.autoUpdateEnabled"
    private static let completedBuildKey = "OShell.updates.localTerminal.lastBuild"
    private static let filename = OShellAppPair.terminalFilename
    private static let certificateMarker = "OShellCodeSigningCertificateSHA256"
    private static let maxDownloadBytes: Int64 = 128 * 1024 * 1024

    struct InstalledInfo: Equatable {
        let url: URL
        let version: String
        let build: Int
        let isLegacyName: Bool
        let isRunning: Bool
    }

    enum Activity: Equatable {
        case idle
        case checking
        case downloading(Double?)
        case installing
        case waitingForExit(version: String, build: Int)
    }

    enum SyncDecision: Equatable {
        case upToDate
        case install
        case confirmAhead
        case staleRemote(requiredBuild: Int, remoteBuild: Int)
        case aheadRemoteSkipped(hostBuild: Int, remoteVersion: String, remoteBuild: Int)
    }

    private struct SyncToken: Equatable {
        let id: UUID
        let isAutomatic: Bool
        let generation: Int
        let repository: String
    }

    private struct PendingInstallation {
        let dmg: URL
        let update: OTermReleaseUpdate
        let interactive: Bool
        let token: SyncToken
    }

    private static var hostBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    static var enabled: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: enabledKey) != nil {
            return defaults.bool(forKey: enabledKey)
        }
        // 兼容旧版本：若尚未写入独立开关键，沿用旧 lastBuild 存在性。
        return defaults.object(forKey: completedBuildKey) != nil
    }

    static func setEnabled(_ value: Bool) {
        let defaults = UserDefaults.standard
        let previouslyEnabled = enabled
        defaults.set(value, forKey: enabledKey)
        if value {
            if defaults.object(forKey: completedBuildKey) == nil {
                defaults.set(hostBuild, forKey: completedBuildKey)
            }
        } else {
            shared.cancelAutomaticWork()
        }
        if value != previouslyEnabled {
            shared.notifyStateChanged()
        }
    }

    static func decideSync(
        installedBuild: Int?,
        installedIsLegacyName: Bool,
        hostBuild: Int,
        remoteVersion: String,
        remoteBuild: Int,
        isAutomatic: Bool
    ) -> SyncDecision {
        if isAutomatic {
            if let installed = installedBuild, !installedIsLegacyName, installed >= hostBuild {
                return .upToDate
            }
            if hostBuild > 0 && remoteBuild < hostBuild {
                return .staleRemote(requiredBuild: hostBuild, remoteBuild: remoteBuild)
            }
            if hostBuild > 0 && remoteBuild > hostBuild {
                return .aheadRemoteSkipped(hostBuild: hostBuild, remoteVersion: remoteVersion, remoteBuild: remoteBuild)
            }
            return .install
        }
        if hostBuild > 0 && remoteBuild < hostBuild {
            if let installed = installedBuild, !installedIsLegacyName, installed >= hostBuild {
                return .upToDate
            }
            return .staleRemote(requiredBuild: hostBuild, remoteBuild: remoteBuild)
        }
        if let installed = installedBuild, !installedIsLegacyName, installed >= remoteBuild {
            return .upToDate
        }
        if hostBuild > 0 && remoteBuild > hostBuild {
            return .confirmAhead
        }
        return .install
    }

    private(set) var activity: Activity = .idle { didSet { notifyStateChanged() } }
    private(set) var lastStatusMessage: String? { didSet { notifyStateChanged() } }
    private(set) var lastErrorMessage: String? { didSet { notifyStateChanged() } }
    private var repositoryConfigured = false
    private var configuredRepository: String = ""
    private var startedObserving = false
    private var automaticGeneration = 0
    private var activeToken: SyncToken?
    private var pending: PendingInstallation?
    private var activeTask: URLSessionDownloadTask?
    private var activeSession: URLSession?
    private var attemptedAutomaticKey: (repository: String, build: Int)?
    private let installGroup = DispatchGroup()

    var isBusy: Bool {
        switch activity {
        case .checking, .downloading, .installing: return true
        case .idle, .waitingForExit: return false
        }
    }

    var isInstalling: Bool { activity == .installing }

    private func notifyStateChanged() {
        let post = { NotificationCenter.default.post(name: Self.stateDidChange, object: self) }
        if Thread.isMainThread { post() } else { DispatchQueue.main.async(execute: post) }
    }

    private var effectiveRepository: String {
        if repositoryConfigured { return configuredRepository }
        let trimmed = configuredRepository.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return (Bundle.main.object(forInfoDictionaryKey: "OShellUpdateRepository") as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isTokenValid(_ token: SyncToken) -> Bool {
        if !token.isAutomatic { return true }
        guard Self.enabled, token.generation == automaticGeneration else { return false }
        return !repositoryConfigured || token.repository.lowercased() == configuredRepository.lowercased()
    }

    private func cancelAutomaticWork() {
        let cancel = { [self] in
            automaticGeneration += 1
            attemptedAutomaticKey = nil
            if let queued = pending, queued.token.isAutomatic {
                pending = nil
                try? FileManager.default.removeItem(at: queued.dmg)
                if case .waitingForExit = activity {
                    activity = .idle
                    lastStatusMessage = nil
                }
            }
            if let current = activeToken, current.isAutomatic {
                activeToken = nil
                activeTask?.cancel()
                activeTask = nil
                activeSession?.invalidateAndCancel()
                activeSession = nil
                switch activity {
                case .checking, .downloading:
                    activity = .idle
                    lastStatusMessage = nil
                case .installing, .idle, .waitingForExit:
                    break
                }
            }
        }
        if Thread.isMainThread { cancel() } else { DispatchQueue.main.sync(execute: cancel) }
    }

    func shutdown() {
        automaticGeneration += 1
        activeToken = nil
        activeTask?.cancel()
        activeTask = nil
        activeSession?.invalidateAndCancel()
        activeSession = nil
        if let queued = pending {
            pending = nil
            try? FileManager.default.removeItem(at: queued.dmg)
        }
        if activity != .installing {
            activity = .idle
        }
        // 若正在执行原子替换和镜像卸载，等待最多 8 秒收尾，避免残留挂载点。
        _ = installGroup.wait(timeout: .now() + 8)
    }

    func configure(repository: String) {
        let normalized = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = !repositoryConfigured || normalized.lowercased() != configuredRepository.lowercased()
        if changed {
            cancelAutomaticWork()
            configuredRepository = normalized
            repositoryConfigured = true
            attemptedAutomaticKey = nil
        }
        attemptAutomaticIfNeeded()
    }

    /// 仅注册应用生命周期观察者；必须等待工作区解锁并调用 `configure(repository:)` 解析真实更新源后再发起网络请求。
    func start() {
        guard !startedObserving else { return }
        startedObserving = true
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(terminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(launched(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
    }

    @objc private func launched(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == Self.terminalIdentifier else { return }
        notifyStateChanged()
    }

    @objc private func terminated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == Self.terminalIdentifier else { return }
        DispatchQueue.main.async {
            self.notifyStateChanged()
            if let queued = self.pending {
                self.pending = nil
                guard self.isTokenValid(queued.token) else {
                    try? FileManager.default.removeItem(at: queued.dmg)
                    if case .waitingForExit = self.activity {
                        self.activity = .idle
                        self.lastStatusMessage = nil
                    }
                    return
                }
                self.applyDownloaded(queued)
            } else {
                self.attemptAutomaticIfNeeded()
            }
        }
    }

    private static var terminalIdentifier: String? {
        Bundle.main.object(forInfoDictionaryKey: "OShellLocalTerminalBundleIdentifier") as? String
    }

    private static func isTerminalRunning() -> Bool {
        guard let identifier = terminalIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains { !$0.isTerminated }
    }

    func installedCopies() -> [InstalledInfo] {
        guard let identifier = Self.terminalIdentifier,
              let hostID = Bundle.main.bundleIdentifier else { return [] }
        let running = Self.isTerminalRunning()
        return OShellAppPair.discoverTerminalBundles(identifier: identifier, hostIdentifier: hostID).map {
            InstalledInfo(url: $0.url, version: $0.version, build: $0.build, isLegacyName: $0.isLegacyName, isRunning: running)
        }
    }

    func installedInfo() -> InstalledInfo? {
        installedCopies().first
    }

    func cancelActiveDownload() {
        activeToken = nil
        activeTask?.cancel()
        activeTask = nil
        activeSession?.invalidateAndCancel()
        activeSession = nil
        if case .downloading = activity { activity = .idle }
    }

    private func attemptAutomaticIfNeeded() {
        guard !OShellAppPair.ownsLocalWindows, repositoryConfigured else { return }
        if let queued = pending {
            if !isTokenValid(queued.token) {
                pending = nil
                try? FileManager.default.removeItem(at: queued.dmg)
                if case .waitingForExit = activity { activity = .idle; lastStatusMessage = nil }
            } else if !Self.isTerminalRunning() {
                pending = nil
                applyDownloaded(queued)
                return
            } else {
                return
            }
        }
        guard !isBusy, Self.enabled else { return }
        let defaults = UserDefaults.standard
        let lastBuild = defaults.integer(forKey: Self.completedBuildKey)
        let hostBuild = Self.hostBuild
        guard hostBuild > lastBuild else { return }
        if let installed = installedInfo(), !installed.isLegacyName, installed.build >= hostBuild {
            defaults.set(hostBuild, forKey: Self.completedBuildKey)
            return
        }
        let repo = configuredRepository
        guard !repo.isEmpty else { return }
        if let previous = attemptedAutomaticKey,
           previous.repository.lowercased() == repo.lowercased(),
           previous.build == hostBuild {
            return
        }
        attemptedAutomaticKey = (repo, hostBuild)
        let token = SyncToken(id: UUID(), isAutomatic: true, generation: automaticGeneration, repository: repo)
        performSync(repository: repo, interactive: false, token: token)
    }

    func installOrUpdateNow(repository: String? = nil, interactive: Bool = true) {
        guard !OShellAppPair.ownsLocalWindows else { return }
        if let queued = pending {
            if !isTokenValid(queued.token) {
                pending = nil
                try? FileManager.default.removeItem(at: queued.dmg)
                activity = .idle
            } else if Self.isTerminalRunning() {
                lastStatusMessage = "已下载 oTerm \(queued.update.version)，请先退出正在运行的 oTerm，退出后将自动完成更新。"
                if interactive {
                    Dialogs.message("已下载 oTerm \(queued.update.version) 安装包。请先退出 oTerm，OShell 会在退出后自动完成安装。")
                }
                return
            } else {
                pending = nil
                applyDownloaded(queued)
                return
            }
        }
        guard !isBusy else { return }
        let rawRepo = (repository ?? effectiveRepository).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawRepo.isEmpty else {
            let msg = "请先填写更新仓库（例如 oshell-desktop/oshell），再安装或更新 oTerm。"
            lastErrorMessage = msg
            if interactive { Dialogs.message(msg) }
            return
        }
        let token = SyncToken(id: UUID(), isAutomatic: false, generation: automaticGeneration, repository: rawRepo)
        performSync(repository: rawRepo, interactive: interactive, token: token)
    }

    private func performSync(repository: String, interactive: Bool, token: SyncToken) {
        let source: UpdateSource
        do { source = try UpdateSource(repository) }
        catch {
            let msg = error.localizedDescription
            lastErrorMessage = msg
            if interactive { Dialogs.message("无法检查 oTerm 更新：\(msg)") }
            return
        }
        guard let publicKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: publicKey)?.count == 32 else {
            let msg = "应用缺少更新校验公钥，请使用完整的 OShell 发布版本。"
            lastErrorMessage = msg
            if interactive { Dialogs.message(msg) }
            return
        }
        activeToken = token
        lastErrorMessage = nil
        lastStatusMessage = "正在检查 oTerm 更新…"
        activity = .checking

        let metadataOverride = Self.testingMetadataURL()
        let flavor = Self.testingFlavor() ?? UpdateFlavor.current
        let metadataURL = metadataOverride ?? source.staticOTermMetadataURL
        let allowLoopback = metadataOverride != nil

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let metadataResult = Result { () throws -> OTermReleaseUpdate in
                let data = try OTermHTTPClient.fetchMetadata(metadataURL)
                if allowLoopback {
                    return try OTermReleaseUpdate.readStaticForTesting(data, source: source, flavor: flavor, publicKeyBase64: publicKey)
                }
                return try OTermReleaseUpdate.readStatic(data, source: source, flavor: flavor, publicKeyBase64: publicKey)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard self.activeToken == token, self.isTokenValid(token) else { return }
                switch metadataResult {
                case .failure(let error):
                    self.activeToken = nil
                    self.activity = .idle
                    self.lastStatusMessage = nil
                    self.lastErrorMessage = error.localizedDescription
                    if interactive {
                        Dialogs.message("无法检查 oTerm 更新：\(error.localizedDescription)")
                    }
                case .success(let remote):
                    let installed = self.installedInfo()
                    let hostBuild = Self.hostBuild
                    let decision = Self.decideSync(
                        installedBuild: installed?.build,
                        installedIsLegacyName: installed?.isLegacyName ?? false,
                        hostBuild: hostBuild,
                        remoteVersion: remote.version,
                        remoteBuild: remote.buildNumber,
                        isAutomatic: token.isAutomatic
                    )
                    switch decision {
                    case .upToDate:
                        self.activeToken = nil
                        if token.isAutomatic, Self.enabled, hostBuild > 0 {
                            UserDefaults.standard.set(hostBuild, forKey: Self.completedBuildKey)
                        }
                        self.activity = .idle
                        self.lastErrorMessage = nil
                        if let installed {
                            self.lastStatusMessage = "oTerm \(installed.version)（build \(installed.build)）已是最新版本。"
                            if interactive { Dialogs.message("已安装的 oTerm \(installed.version) 已经是最新版本。") }
                        }
                        return
                    case .staleRemote(let requiredBuild, let remoteBuild):
                        self.activeToken = nil
                        self.activity = .idle
                        let message = "远端 oTerm 更新信息尚未同步到当前 OShell 版本（需要 build \(requiredBuild)，远端仍为 build \(remoteBuild)），请稍后在更新设置中重试。"
                        self.lastStatusMessage = nil
                        self.lastErrorMessage = message
                        if interactive { Dialogs.message(message) }
                        return
                    case .aheadRemoteSkipped(let currentHostBuild, let remoteVersion, let remoteBuild):
                        self.activeToken = nil
                        self.activity = .idle
                        let message = "远端最新 oTerm \(remoteVersion)（build \(remoteBuild)）高于当前 OShell（build \(currentHostBuild)）；为保持同版本兼容，暂未自动安装。请先更新 OShell，或点击按钮手动安装。"
                        self.lastStatusMessage = message
                        self.lastErrorMessage = nil
                        return
                    case .confirmAhead:
                        guard remote.isCompatible(with: ProcessInfo.processInfo.operatingSystemVersion) else {
                            self.activeToken = nil
                            self.activity = .idle
                            let msg = "当前 macOS 版本低于 oTerm \(remote.version) 要求的 macOS \(remote.minimumSystemVersion)，已保留现有安装。"
                            self.lastStatusMessage = nil
                            self.lastErrorMessage = msg
                            if interactive { Dialogs.message(msg) }
                            return
                        }
                        if interactive {
                            let proceed = Dialogs.confirm(
                                "安装更高版本的 oTerm \(remote.version)？",
                                text: "远端 oTerm \(remote.version)（build \(remote.buildNumber)）高于当前 OShell（build \(hostBuild)）。建议优先升级 OShell 以保持完全兼容；若仍需安装该版本 oTerm，可点击继续。",
                                action: "继续安装"
                            )
                            guard proceed, self.activeToken == token else {
                                self.activeToken = nil
                                self.activity = .idle
                                self.lastStatusMessage = nil
                                return
                            }
                        }
                        self.downloadAndInstall(remote: remote, flavor: flavor, interactive: interactive, allowLoopback: allowLoopback, token: token)
                    case .install:
                        guard remote.isCompatible(with: ProcessInfo.processInfo.operatingSystemVersion) else {
                            self.activeToken = nil
                            self.activity = .idle
                            let msg = "当前 macOS 版本低于 oTerm \(remote.version) 要求的 macOS \(remote.minimumSystemVersion)，已保留现有安装。"
                            self.lastStatusMessage = nil
                            self.lastErrorMessage = msg
                            if interactive { Dialogs.message(msg) }
                            return
                        }
                        self.downloadAndInstall(remote: remote, flavor: flavor, interactive: interactive, allowLoopback: allowLoopback, token: token)
                    }
                }
            }
        }
    }

    private func downloadAndInstall(remote: OTermReleaseUpdate, flavor: UpdateFlavor, interactive: Bool, allowLoopback: Bool, token: SyncToken) {
        activity = .downloading(0)
        lastStatusMessage = "正在下载 oTerm \(remote.version)…"
        lastErrorMessage = nil

        let helper = OTermDownloadDelegate(
            expectedSize: Int64(remote.size),
            maxBytes: Self.maxDownloadBytes,
            allowLoopback: allowLoopback,
            onProgress: { [weak self] fraction in
                DispatchQueue.main.async {
                    guard let self, self.activeToken == token, self.isTokenValid(token), case .downloading = self.activity else { return }
                    self.activity = .downloading(fraction)
                    if let fraction {
                        self.lastStatusMessage = "正在下载 oTerm \(remote.version)（\(Int((fraction * 100).rounded()))%）…"
                    }
                }
            },
            onCompletion: { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    let valid = self.activeToken == token && self.isTokenValid(token)
                    if self.activeToken == token {
                        self.activeToken = nil
                        self.activeTask = nil
                        self.activeSession?.finishTasksAndInvalidate()
                        self.activeSession = nil
                    }
                    guard valid else {
                        if case .success(let stagedDMG) = result { try? FileManager.default.removeItem(at: stagedDMG) }
                        return
                    }
                    switch result {
                    case .failure(let error):
                        self.activity = .idle
                        self.lastStatusMessage = nil
                        self.lastErrorMessage = error.localizedDescription
                        if interactive {
                            Dialogs.message("下载 oTerm 失败：\(error.localizedDescription)")
                        }
                    case .success(let stagedDMG):
                        let queued = PendingInstallation(dmg: stagedDMG, update: remote, interactive: interactive, token: token)
                        self.applyDownloaded(queued, flavor: flavor)
                    }
                }
            }
        )
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: helper, delegateQueue: nil)
        var request = URLRequest(url: remote.archiveURL, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("OShell-Update", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        activeSession = session
        activeTask = task
        task.resume()
    }

    private func applyDownloaded(_ item: PendingInstallation, flavor: UpdateFlavor = LocalTerminalUpdate.testingFlavor() ?? UpdateFlavor.current) {
        guard isTokenValid(item.token) else {
            try? FileManager.default.removeItem(at: item.dmg)
            activity = .idle
            lastStatusMessage = nil
            return
        }
        if Self.isTerminalRunning() {
            pending = item
            activity = .waitingForExit(version: item.update.version, build: item.update.buildNumber)
            lastErrorMessage = nil
            lastStatusMessage = "oTerm \(item.update.version) 已下载完成，退出正在运行的 oTerm 后会自动安装。"
            if item.interactive {
                Dialogs.message("oTerm \(item.update.version) 已下载完成。请先退出 oTerm，OShell 会在退出后自动完成替换。")
            }
            return
        }
        activity = .installing
        lastStatusMessage = "正在校验并安装 oTerm \(item.update.version)…"
        lastErrorMessage = nil

        let existing = installedInfo()
        installGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { self?.installGroup.leave() }
            let outcome: Result<Bool, Error> = Result {
                guard let identifier = Self.terminalIdentifier,
                      let hostID = Bundle.main.bundleIdentifier else {
                    throw ModelError.invalid("应用缺少 oTerm 身份标识配置。")
                }
                let destination = try Self.resolveDestination(existing: existing)
                let expectedHostCert = Bundle.main.object(forInfoDictionaryKey: Self.certificateMarker) as? String
                return try Self.install(
                    dmg: item.dmg,
                    expectedSHA256: item.update.sha256,
                    expectedSize: item.update.size,
                    destination: destination,
                    identifier: identifier,
                    host: hostID,
                    version: item.update.version,
                    build: item.update.buildNumber,
                    expectedArchitecture: flavor == .arm64 ? "arm64" : "x86_64",
                    expectedHostCertificate: expectedHostCert,
                    running: { Self.isTerminalRunning() }
                )
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch outcome {
                case .success(true):
                    try? FileManager.default.removeItem(at: item.dmg)
                    let hostBuild = Self.hostBuild
                    if Self.enabled, hostBuild > 0, item.update.buildNumber >= hostBuild {
                        // 完成进度只记录当前 OShell build，绝不写入超出主程序的远端 build。
                        UserDefaults.standard.set(hostBuild, forKey: Self.completedBuildKey)
                    }
                    self.activity = .idle
                    self.lastErrorMessage = nil
                    self.lastStatusMessage = "已安装 oTerm \(item.update.version)（build \(item.update.build)）。"
                    if item.interactive {
                        Dialogs.message("oTerm \(item.update.version) 已安装并验证完成。")
                    }
                case .success(false):
                    if self.isTokenValid(item.token) {
                        self.pending = item
                        self.activity = .waitingForExit(version: item.update.version, build: item.update.buildNumber)
                        self.lastStatusMessage = "oTerm 正在运行，退出后会自动完成安装。"
                    } else {
                        try? FileManager.default.removeItem(at: item.dmg)
                        self.activity = .idle
                        self.lastStatusMessage = nil
                    }
                case .failure(let error):
                    try? FileManager.default.removeItem(at: item.dmg)
                    self.activity = .idle
                    self.lastStatusMessage = nil
                    self.lastErrorMessage = error.localizedDescription
                    if item.interactive {
                        Dialogs.message("oTerm 安装或更新失败：\(error.localizedDescription)")
                    } else if self.isTokenValid(item.token) {
                        PopupPresentation.enqueueTopLevelModal(over: nil) {
                            Dialogs.message("oTerm 尚未完成自动更新：\(error.localizedDescription)\n可在「OShell → 设置 → 更新」中重试，或手动下载同版本 oTerm DMG 安装。")
                        }
                    }
                }
            }
        }
    }

    static func resolveDestination(
        existing: InstalledInfo? = nil,
        siblingOf bundleURL: URL = Bundle.main.bundleURL,
        userApplications: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ) throws -> URL {
        let fm = FileManager.default
        if let existing {
            let folder = existing.url.deletingLastPathComponent()
            guard fm.isWritableFile(atPath: folder.path) else {
                throw ModelError.invalid("当前已安装的 oTerm 位于 \(existing.url.path)，但该目录不可写，无法原地更新（为避免产生重复副本，未安装到其他目录）。请手动下载 oTerm DMG 覆盖安装。")
            }
            return folder.appendingPathComponent(Self.filename)
        }
        let siblingFolder = bundleURL.deletingLastPathComponent()
        if fm.isWritableFile(atPath: siblingFolder.path) {
            return siblingFolder.appendingPathComponent(Self.filename)
        }
        try fm.createDirectory(at: userApplications, withIntermediateDirectories: true)
        return userApplications.appendingPathComponent(Self.filename)
    }

    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    private static func checkedCode(_ url: URL, requirement: SecRequirement? = nil) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess else {
            throw ModelError.invalid("oTerm 的代码签名校验未通过。")
        }
        return code
    }

    private static func sha256Hex(of file: URL) throws -> (String, Int) {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        var total = 0
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 1_048_576) }
            guard let chunk, !chunk.isEmpty else { break }
            total += chunk.count
            hasher.update(data: chunk)
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), total)
    }

    private static func verifyMachOArchitecture(_ binary: URL, expectedArchitecture: String) throws {
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
        probe.arguments = ["-archs", binary.path]
        let out = Pipe()
        probe.standardOutput = out
        probe.standardError = Pipe()
        try probe.run()
        probe.waitUntilExit()
        guard probe.terminationStatus == 0 else {
            throw ModelError.invalid("无法检查 oTerm 可执行文件架构。")
        }
        let arches = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(whereSeparator: \.isWhitespace).map(String.init)
        guard arches.contains(expectedArchitecture) else {
            throw ModelError.invalid("oTerm 安装包架构（\(arches.joined(separator: ","))）与当前 Mac 架构（\(expectedArchitecture)）不匹配。")
        }
    }

    /// Returns false when a live terminal should be retried after it exits.
    static func install(
        dmg: URL,
        expectedSHA256: String,
        expectedSize: Int,
        destination: URL,
        identifier: String,
        host: String,
        version expectedVersion: String? = nil,
        build: Int,
        expectedArchitecture: String? = nil,
        expectedHostCertificate: String?,
        currentOS: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        running: () -> Bool
    ) throws -> Bool {
        if running() { return false }
        let fm = FileManager.default
        let stage = destination.deletingLastPathComponent().appendingPathComponent(".oshell-terminal-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }

        // Copy into a private 0700 stage before hashing/mounting to prevent TOCTOU swaps.
        let verifiedDMG = stage.appendingPathComponent("verified.dmg")
        try fm.copyItem(at: dmg, to: verifiedDMG)
        let (actualHash, actualSize) = try sha256Hex(of: verifiedDMG)
        guard actualSize == expectedSize, actualHash == expectedSHA256.lowercased() else {
            throw ModelError.invalid("oTerm 安装包大小或 SHA-256 校验不匹配。")
        }

        let mountPoint = stage.appendingPathComponent("mount", isDirectory: true)
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: false)
        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path, verifiedDMG.path]
        let attachErr = Pipe()
        attach.standardOutput = Pipe()
        attach.standardError = attachErr
        try attach.run()
        attach.waitUntilExit()
        guard attach.terminationStatus == 0 else {
            throw ModelError.invalid("无法挂载 oTerm 安装镜像。")
        }
        defer {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", "-force", mountPoint.path]
            detach.standardOutput = Pipe()
            detach.standardError = Pipe()
            try? detach.run()
            detach.waitUntilExit()
        }

        let mountedApp = mountPoint.appendingPathComponent(filename)
        guard exists(mountedApp) else {
            throw ModelError.invalid("镜像中缺少 oTerm.app。")
        }
        let source = stage.appendingPathComponent(filename)
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copy.arguments = [mountedApp.path, source.path]
        try copy.run()
        copy.waitUntilExit()
        guard copy.terminationStatus == 0 else {
            throw ModelError.invalid("无法从镜像提取 oTerm.app。")
        }

        func readInfo(_ url: URL, legacyLauncher: Bool = false) throws -> (version: String, build: Int, minimumOS: String?, executableURL: URL, certificate: String?) {
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isSymbolicLink != true, values.isDirectory == true,
                  let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == identifier,
                  info["OShellHostBundleIdentifier"] as? String == host,
                  legacyLauncher || info["OShellOwnsLocalWindows"] as? Bool == true,
                  let raw = info["CFBundleVersion"] as? String, let value = Int(raw),
                  let execName = info["CFBundleExecutable"] as? String, !execName.isEmpty else {
                throw ModelError.invalid("应用身份不匹配：\(url.lastPathComponent)")
            }
            let execURL = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
            var st = stat()
            guard lstat(execURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, fm.isExecutableFile(atPath: execURL.path) else {
                throw ModelError.invalid("应用缺少可执行文件：\(url.lastPathComponent)")
            }
            let shortVersion = info["CFBundleShortVersionString"] as? String ?? ""
            return (shortVersion, value, info["LSMinimumSystemVersion"] as? String, execURL, info[certificateMarker] as? String)
        }

        let sourceMeta = try readInfo(source)
        guard sourceMeta.build == build else {
            throw ModelError.invalid("oTerm 安装包 build 与签名元数据不匹配。")
        }
        if let expectedVersion, !expectedVersion.isEmpty, sourceMeta.version != expectedVersion {
            throw ModelError.invalid("oTerm 安装包版本号与签名元数据不匹配。")
        }
        if let minimumOS = sourceMeta.minimumOS, !OTermReleaseUpdate.isSystemVersion(currentOS, atLeast: minimumOS) {
            throw ModelError.invalid("当前 macOS 版本低于 oTerm 要求的 macOS \(minimumOS)，未替换现有应用。")
        }
        if let expectedArchitecture {
            try verifyMachOArchitecture(sourceMeta.executableURL, expectedArchitecture: expectedArchitecture)
        }
        if let expectedHostCertificate, !expectedHostCertificate.isEmpty {
            guard sourceMeta.certificate == expectedHostCertificate else {
                throw ModelError.invalid("oTerm 的签名证书与 OShell 主程序不一致。")
            }
        }
        let code = try checkedCode(source)

        let legacy = destination.deletingLastPathComponent().appendingPathComponent(OShellAppPair.previousTerminalFilename)
        let installed = exists(destination) ? destination : legacy
        let replacing = exists(installed)
        if replacing {
            let previous = try readInfo(installed, legacyLauncher: installed == legacy)
            var requirement: SecRequirement?
            guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else {
                throw ModelError.invalid("无法验证已安装的 oTerm 签名要求。")
            }
            _ = try checkedCode(installed, requirement: requirement)
            if previous.build > build { return true }
            if previous.build == build && installed == destination,
               let info = NSDictionary(contentsOf: installed.appendingPathComponent("Contents/Info.plist")),
               info["CFBundleName"] as? String == "oTerm" { return true }
        }
        if running() { return false }
        if replacing && installed == legacy {
            guard renameatx_np(AT_FDCWD, legacy.path, AT_FDCWD, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        // A pinned Dock item can track the old directory by its file ID.
        // Keep that directory through the rename and swap its signed contents.
        let migrating = replacing && installed == legacy
        let incoming = migrating ? source.appendingPathComponent("Contents") : source
        let target = migrating ? destination.appendingPathComponent("Contents") : destination
        guard renameatx_np(AT_FDCWD, incoming.path, AT_FDCWD, target.path, UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            if replacing && installed == legacy {
                _ = renameatx_np(AT_FDCWD, destination.path, AT_FDCWD, legacy.path, UInt32(RENAME_EXCL))
            }
            throw error
        }
        NSWorkspace.shared.noteFileSystemChanged(destination.path)
        return true
    }

    private static func testingMetadataURL() -> URL? {
        #if OSHELL_TEST_HARNESS
        guard let raw = (Bundle.main.object(forInfoDictionaryKey: "OShellTestOTermMetadataURL") as? String)
                ?? ProcessInfo.processInfo.environment["OSHELL_OTERM_UPDATE_METADATA_URL"],
              let url = URL(string: raw),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "http", parts.host == "127.0.0.1" else { return nil }
        return url
        #else
        return nil
        #endif
    }

    private static func testingFlavor() -> UpdateFlavor? {
        #if OSHELL_TEST_HARNESS
        if let raw = ProcessInfo.processInfo.environment["OSHELL_OTERM_UPDATE_FLAVOR"],
           let flavor = UpdateFlavor(rawValue: raw) { return flavor }
        #endif
        return nil
    }
}

private final class OTermHTTPClient: NSObject, URLSessionDataDelegate {
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var data = Data()
    private var response: HTTPURLResponse?
    private var failure: Error?

    static func fetchMetadata(_ url: URL) throws -> Data {
        let client = OTermHTTPClient()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: client, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OShell-Update", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: request).resume()
        guard client.done.wait(timeout: .now() + 28) == .success else {
            throw ModelError.invalid("连接 oTerm 更新站点超时，请检查网络或代理后重试。")
        }
        client.lock.lock(); defer { client.lock.unlock() }
        if let error = client.failure { throw error }
        guard client.response?.statusCode == 200 else {
            let status = client.response?.statusCode ?? 0
            if status == 404 {
                throw ModelError.invalid("当前更新仓库尚未发布独立的 oTerm 更新索引（HTTP 404）。")
            }
            throw ModelError.invalid("获取 oTerm 更新信息失败（HTTP \(status)）。")
        }
        return client.data
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock(); self.response = response as? HTTPURLResponse; lock.unlock()
        completionHandler(response.expectedContentLength > 1_048_576 ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        if data.count + chunk.count > 1_048_576 {
            failure = ModelError.invalid("oTerm 静态更新信息过大。")
            dataTask.cancel()
        } else {
            data.append(chunk)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); if failure == nil { failure = error }; lock.unlock(); done.signal()
    }
}

private final class OTermDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let expectedSize: Int64
    private let maxBytes: Int64
    private let allowLoopback: Bool
    private let onProgress: (Double?) -> Void
    private let onCompletion: (Result<URL, Error>) -> Void
    private var finished = false
    private var stagedFile: URL?
    private var validationError: Error?

    init(expectedSize: Int64, maxBytes: Int64, allowLoopback: Bool, onProgress: @escaping (Double?) -> Void, onCompletion: @escaping (Result<URL, Error>) -> Void) {
        self.expectedSize = expectedSize
        self.maxBytes = maxBytes
        self.allowLoopback = allowLoopback
        self.onProgress = onProgress
        self.onCompletion = onCompletion
    }

    private func complete(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        onCompletion(result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, let scheme = url.scheme?.lowercased() else { completionHandler(nil); return }
        if scheme == "https" {
            completionHandler(request)
        } else if allowLoopback && scheme == "http" && url.host == "127.0.0.1" {
            completionHandler(request)
        } else {
            validationError = ModelError.invalid("拒绝不安全的非 HTTPS 下载重定向。")
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > maxBytes || (totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite > maxBytes) {
            validationError = ModelError.invalid("oTerm 安装包体积超过安全上限。")
            downloadTask.cancel()
            return
        }
        let denom = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        onProgress(denom > 0 ? min(1.0, max(0.0, Double(totalBytesWritten) / Double(denom))) : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            validationError = ModelError.invalid("下载 oTerm 安装包失败（HTTP \(http.statusCode)）。")
            return
        }
        let fm = FileManager.default
        let target = fm.temporaryDirectory.appendingPathComponent("oshell-oterm-download-\(UUID().uuidString).dmg")
        do {
            try fm.moveItem(at: location, to: target)
            stagedFile = target
        } catch {
            validationError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let validationError {
            if let stagedFile { try? FileManager.default.removeItem(at: stagedFile) }
            complete(.failure(validationError))
        } else if let error {
            if let stagedFile { try? FileManager.default.removeItem(at: stagedFile) }
            complete(.failure(error))
        } else if let stagedFile {
            complete(.success(stagedFile))
        } else {
            complete(.failure(ModelError.invalid("未收到完整的 oTerm 安装包。")))
        }
    }
}
