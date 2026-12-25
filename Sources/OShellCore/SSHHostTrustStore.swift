// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import Foundation

/// 管理本机单一规范化的 SSH `known_hosts` 信任文件，避免开启/关闭同步或切换保护模式时
/// 在多个 `known_hosts` 路径间跳转导致已信任的主机指纹“丢失”。
public enum SSHHostTrustStore {
    private static let lock = NSLock()
    private static var reconciledSignatures = [String: String]()

    /// 清除内存中的迁移缓存（仅供测试使用）。
    public static func resetCacheForTesting() {
        lock.lock()
        reconciledSignatures.removeAll()
        lock.unlock()
    }

    private static func normalizedDirectory(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func isInside(_ candidate: URL, root: URL) -> Bool {
        let a = normalizedDirectory(candidate).path
        let b = normalizedDirectory(root).path
        return a == b || a.hasPrefix(b + "/")
    }

    private static func legacyHostTrustURL(for storeURL: URL, hostTrustRoot: URL) -> URL {
        let id = PlatformDigest.sha256(Data(storeURL.path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return hostTrustRoot.appendingPathComponent(id, isDirectory: true).appendingPathComponent("known_hosts")
    }

    /// 计算当前配置存储对应的规范化 `known_hosts` 路径。
    ///
    /// 自本地副本 v2 起，`store.url` 始终位于本机状态目录且不直接复制到同步目标；
    /// 因此只要配置目录位于 `localStateDirectory` 内，无论是否启用同步或主密码保护，
    /// 始终使用同一个本机 `known_hosts`，不再因切换同步方式而切换路径。
    /// 仅当兼容旧版直接指向外部共享目录的 `store.url` 且要求主密码保护时，才隔离到 `hostTrustRoot`。
    public static func canonicalURL(
        storeURL: URL,
        requiresMasterProtection: Bool,
        localStateDirectory: URL = StorageLocation.localStateDirectory,
        hostTrustRoot: URL
    ) -> URL {
        let storeDir = storeURL.deletingLastPathComponent()
        if !requiresMasterProtection || isInside(storeDir, root: localStateDirectory) {
            return storeDir.appendingPathComponent("known_hosts")
        }
        return legacyHostTrustURL(for: storeURL, hostTrustRoot: hostTrustRoot)
    }

    /// 返回规范化 `known_hosts` 路径，并在检测到历史分裂路径存在已信任记录时安全、幂等地合并。
    public static func resolve(
        storeURL: URL,
        requiresMasterProtection: Bool,
        localStateDirectory: URL = StorageLocation.localStateDirectory,
        hostTrustRoot: URL
    ) -> URL {
        let canonical = canonicalURL(
            storeURL: storeURL,
            requiresMasterProtection: requiresMasterProtection,
            localStateDirectory: localStateDirectory,
            hostTrustRoot: hostTrustRoot
        )
        let folder = canonical.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let candidates = legacyCandidates(
            storeURL: storeURL,
            canonical: canonical,
            localStateDirectory: localStateDirectory,
            hostTrustRoot: hostTrustRoot
        )
        guard !candidates.isEmpty else { return canonical }

        let signature = fileSignature(for: canonical) + "|" + candidates.map(fileSignature(for:)).joined(separator: "|")
        lock.lock()
        let alreadyReconciled = reconciledSignatures[canonical.path] == signature
        lock.unlock()
        if alreadyReconciled { return canonical }

        let primaryData = try? SharedDataFile.readIfPresent(canonical)
        let legacyData = candidates.compactMap { try? SharedDataFile.readIfPresent($0) }.filter { !$0.isEmpty }
        if !legacyData.isEmpty, let merged = mergeKnownHostsIfNeeded(primary: primaryData, legacy: legacyData) {
            try? PrivateFile.write(merged, to: canonical)
        }

        let updatedSignature = fileSignature(for: canonical) + "|" + candidates.map(fileSignature(for:)).joined(separator: "|")
        lock.lock()
        reconciledSignatures[canonical.path] = updatedSignature
        lock.unlock()
        return canonical
    }

    private static func legacyCandidates(
        storeURL: URL,
        canonical: URL,
        localStateDirectory: URL,
        hostTrustRoot: URL
    ) -> [URL] {
        let fm = FileManager.default
        let canonicalPath = canonical.standardizedFileURL.resolvingSymlinksInPath().path
        var raw = [URL]()
        var seen = Set<String>([canonicalPath])

        func appendIfPresent(_ url: URL) {
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            guard !seen.contains(resolved.path), fm.fileExists(atPath: resolved.path) else { return }
            seen.insert(resolved.path)
            raw.append(url)
        }

        // 1. 同 storeURL 哈希出来的历史 host-trust 目录（以及 standardized 变体）。
        appendIfPresent(legacyHostTrustURL(for: storeURL, hostTrustRoot: hostTrustRoot))
        appendIfPresent(legacyHostTrustURL(for: storeURL.standardizedFileURL, hostTrustRoot: hostTrustRoot))

        // 2. 若当前位于标准本机状态目录（如 ~/Library/Application Support/OShell），
        // 扫描 host-trust/*/known_hosts（旧版直接同步目录迁移前生成的路径），按修改时间从新到旧排序。
        let storeDir = normalizedDirectory(storeURL.deletingLastPathComponent())
        let localDir = normalizedDirectory(localStateDirectory)
        if storeDir.path == localDir.path,
           let children = try? fm.contentsOfDirectory(at: hostTrustRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let candidate = child.appendingPathComponent("known_hosts")
                appendIfPresent(candidate)
            }
        } else {
            // 3. 反向兜底：若仍处于外部共享目录的隔离模式，也兼容读取同目录下旧 known_hosts（只读合并）。
            appendIfPresent(storeURL.deletingLastPathComponent().appendingPathComponent("known_hosts"))
        }

        return raw.sorted { lhs, rhs in
            modificationTime(lhs) > modificationTime(rhs)
        }
    }

    private static func modificationTime(_ url: URL) -> TimeInterval {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    }

    private static func fileSignature(for url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return url.path + ":missing"
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? -1
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path):\(size):\(mtime)"
    }

    /// 将历史 `known_hosts` 合并进主文件。仅补充主文件中缺失的主机/密钥类型条目，
    /// 绝不覆盖主文件中已有的同主机同类型密钥（避免把已轮换/淘汰的旧指纹重新带回）。
    /// 返回 `nil` 表示主文件已完整包含所有有效记录，无需写盘。
    public static func mergeKnownHostsIfNeeded(primary: Data?, legacy: [Data]) -> Data? {
        let primaryText = primary.map { String(decoding: $0, as: UTF8.self) } ?? ""
        var seenExact = Set<String>()
        var seenHostKeyTypes = Set<String>()

        func recordExisting(line: String) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return }
            seenExact.insert(trimmed)
            let fields = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 3, !fields[0].hasPrefix("@") else { return }
            let keyType = String(fields[1]).lowercased()
            for token in fields[0].split(separator: ",", omittingEmptySubsequences: true) {
                seenHostKeyTypes.insert(token.lowercased() + "|" + keyType)
            }
        }

        for line in primaryText.components(separatedBy: "\n") {
            recordExisting(line: line)
        }

        var appended = [String]()
        for blob in legacy {
            let text = String(decoding: blob, as: UTF8.self)
            for rawLine in text.components(separatedBy: "\n") {
                let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
                guard !seenExact.contains(trimmed) else { continue }

                let fields = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard fields.count >= 3 else { continue }
                let hostField = String(fields[0])

                if hostField.hasPrefix("@") {
                    // 保留 @cert-authority / @revoked 规则，仅按整行去重。
                    seenExact.insert(trimmed)
                    appended.append(trimmed)
                    continue
                }

                // 忽略明显损坏或截断的 base64 公钥记录。
                guard let keyBytes = Data(base64Encoded: String(fields[2])), !keyBytes.isEmpty else { continue }
                let keyType = String(fields[1]).lowercased()
                let tokens = hostField.split(separator: ",", omittingEmptySubsequences: true).map(String.init)
                guard !tokens.isEmpty else { continue }

                let remaining = tokens.filter { !seenHostKeyTypes.contains($0.lowercased() + "|" + keyType) }
                guard !remaining.isEmpty else { continue }

                let outputLine: String
                if remaining.count == tokens.count {
                    outputLine = trimmed
                } else if let range = trimmed.range(of: hostField) {
                    outputLine = trimmed.replacingCharacters(in: range, with: remaining.joined(separator: ","))
                } else {
                    continue
                }

                seenExact.insert(trimmed)
                seenExact.insert(outputLine)
                for token in remaining {
                    seenHostKeyTypes.insert(token.lowercased() + "|" + keyType)
                }
                appended.append(outputLine)
            }
        }

        guard !appended.isEmpty else { return nil }

        var result = primaryText
        if !result.isEmpty && !result.hasSuffix("\n") {
            result.append("\n")
        }
        result.append(appended.joined(separator: "\n"))
        result.append("\n")
        return Data(result.utf8)
    }
}
