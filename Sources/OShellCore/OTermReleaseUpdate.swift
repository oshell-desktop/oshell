// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import CryptoKit
import Foundation

/// Verified update descriptor for standalone oTerm DMGs fetched from GitHub Pages.
public struct OTermReleaseUpdate: Equatable {
    public let version: String
    public let build: String
    public let buildNumber: Int
    public let minimumSystemVersion: String
    public let file: String
    public let size: Int
    public let sha256: String
    public let archiveURL: URL

    private struct StaticPlatform: Decodable {
        let file: String
        let size: Int
        let sha256: String
        let signedMetadata: String
    }

    private struct StaticDocument: Decodable {
        let format: String
        let repository: String
        let version: String
        let build: String
        let platforms: [String: StaticPlatform]
    }

    private struct Envelope: Decodable {
        let payload: String
        let signature: String
    }

    private struct SignedPayload: Decodable {
        let format: String
        let repository: String
        let tag: String
        let version: String
        let build: String
        let flavor: String
        let minimumSystemVersion: String
        let file: String
        let size: Int
        let sha256: String
        let url: String
    }

    public static func parseSystemVersion(_ raw: String) -> OperatingSystemVersion? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var nums = [Int]()
        for part in parts {
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(part), value >= 0 else {
                return nil
            }
            nums.append(value)
        }
        return OperatingSystemVersion(
            majorVersion: nums[0],
            minorVersion: nums.count > 1 ? nums[1] : 0,
            patchVersion: nums.count > 2 ? nums[2] : 0
        )
    }

    public static func isSystemVersion(_ current: OperatingSystemVersion, atLeast minimum: String) -> Bool {
        guard let required = parseSystemVersion(minimum) else { return false }
        if current.majorVersion != required.majorVersion { return current.majorVersion > required.majorVersion }
        if current.minorVersion != required.minorVersion { return current.minorVersion > required.minorVersion }
        return current.patchVersion >= required.patchVersion
    }

    public func isCompatible(with currentOS: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        Self.isSystemVersion(currentOS, atLeast: minimumSystemVersion)
    }

    public static func readStatic(_ data: Data, source: UpdateSource, flavor: UpdateFlavor, publicKeyBase64: String) throws -> OTermReleaseUpdate {
        try readStatic(data, source: source, flavor: flavor, publicKeyBase64: publicKeyBase64, allowLocalLoopbackURL: false)
    }

    public static func readStaticForTesting(_ data: Data, source: UpdateSource, flavor: UpdateFlavor, publicKeyBase64: String) throws -> OTermReleaseUpdate {
        try readStatic(data, source: source, flavor: flavor, publicKeyBase64: publicKeyBase64, allowLocalLoopbackURL: true)
    }

    private static func readStatic(_ data: Data, source: UpdateSource, flavor: UpdateFlavor, publicKeyBase64: String, allowLocalLoopbackURL: Bool) throws -> OTermReleaseUpdate {
        guard data.count <= 1_048_576 else { throw ModelError.invalid("oTerm 更新信息过大。") }
        let document: StaticDocument
        do { document = try JSONDecoder().decode(StaticDocument.self, from: data) }
        catch { throw ModelError.invalid("oTerm 静态更新信息格式无效，请联系维护者。") }
        guard document.format == "OShell.static-oterm-updates.v1",
              document.repository.lowercased() == source.repository.lowercased(),
              let platform = document.platforms[flavor.rawValue],
              platform.size > 0 else {
            throw ModelError.invalid("oTerm 更新信息缺少当前系统的签名数据，或仓库不匹配。")
        }
        let verified = try verifyEnvelope(platform.signedMetadata, source: source, flavor: flavor, publicKeyBase64: publicKeyBase64, allowLocalLoopbackURL: allowLocalLoopbackURL)
        guard verified.version == document.version,
              verified.build == document.build,
              verified.file == platform.file,
              verified.size == platform.size,
              verified.sha256 == platform.sha256.lowercased() else {
            throw ModelError.invalid("oTerm 静态索引与已签名元数据不一致。")
        }
        return verified
    }

    public static func verifyEnvelope(_ encoded: String, source: UpdateSource, flavor: UpdateFlavor, publicKeyBase64: String, allowLocalLoopbackURL: Bool = false) throws -> OTermReleaseUpdate {
        guard let publicKeyRaw = Data(base64Encoded: publicKeyBase64), publicKeyRaw.count == 32,
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyRaw) else {
            throw ModelError.invalid("应用缺少有效的更新校验公钥。")
        }
        guard let rawEnvelope = Data(base64Encoded: encoded), rawEnvelope.count <= 32_768 else {
            throw ModelError.invalid("oTerm 签名更新信息无效或过大。")
        }
        let envelope: Envelope
        do { envelope = try JSONDecoder().decode(Envelope.self, from: rawEnvelope) }
        catch { throw ModelError.invalid("oTerm 签名封装格式无效。") }
        guard let payloadBytes = Data(base64Encoded: envelope.payload), payloadBytes.count <= 32_768,
              let signatureBytes = Data(base64Encoded: envelope.signature), signatureBytes.count == 64 else {
            throw ModelError.invalid("oTerm 签名数据长度无效。")
        }
        guard publicKey.isValidSignature(signatureBytes, for: payloadBytes) else {
            throw ModelError.invalid("oTerm 更新元数据签名验证失败。")
        }
        let payload: SignedPayload
        do { payload = try JSONDecoder().decode(SignedPayload.self, from: payloadBytes) }
        catch { throw ModelError.invalid("oTerm 签名内容解析失败。") }
        let expectedFile = "oTerm-\(payload.version)-\(flavor.rawValue).dmg"
        guard payload.format == "OShell.oterm-update.v1",
              payload.repository.lowercased() == source.repository.lowercased(),
              payload.version.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil,
              payload.tag == "v" + payload.version,
              payload.build.range(of: "^[1-9][0-9]{0,17}$", options: .regularExpression) != nil,
              let buildNumber = Int(payload.build),
              payload.flavor == flavor.rawValue,
              flavor.acceptsMinimumOS(payload.minimumSystemVersion),
              payload.file == expectedFile,
              payload.size > 0,
              payload.sha256.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              let archiveURL = URL(string: payload.url) else {
            throw ModelError.invalid("oTerm 签名更新信息的版本、平台或校验值无效。")
        }
        let validURL: Bool
        if allowLocalLoopbackURL,
           let parts = URLComponents(url: archiveURL, resolvingAgainstBaseURL: false),
           parts.scheme == "http", parts.host == "127.0.0.1", archiveURL.lastPathComponent == expectedFile {
            validURL = true
        } else {
            validURL = source.acceptsOTermArchive(archiveURL, flavor: flavor)
                && archiveURL.path.lowercased() == "/\(source.repository)/releases/download/\(payload.tag)/\(expectedFile)".lowercased()
        }
        guard validURL else {
            throw ModelError.invalid("oTerm 更新下载地址与当前仓库或平台不匹配。")
        }
        return OTermReleaseUpdate(
            version: payload.version,
            build: payload.build,
            buildNumber: buildNumber,
            minimumSystemVersion: payload.minimumSystemVersion,
            file: payload.file,
            size: payload.size,
            sha256: payload.sha256,
            archiveURL: archiveURL
        )
    }
}
