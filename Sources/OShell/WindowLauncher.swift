// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import OShellCore

enum WindowLauncher: String {
    case localTerminal = "local-terminal"
    case workspace
    case focusWorkspace = "focus-workspace"
    case preferences = "preferences"

    static let exported: [WindowLauncher] = [.localTerminal, .workspace]

    var title: String {
        self == .localTerminal ? "oTerm" : "OShell 会话工作区"
    }

    init?(file: URL) {
        guard file.isFileURL, file.pathExtension.lowercased() == "oshellwindow",
              let data = try? SharedDataFile.readIfPresent(file, maximumSize: 32),
              let value = String(data: data, encoding: .utf8) else { return nil }
        self.init(rawValue: value.trimmingCharacters(in: .newlines))
    }

    @discardableResult static func export(to directory: URL) throws -> [URL] {
        var urls = [URL]()
        for mode in exported {
            let url = directory.appendingPathComponent(mode.title + ".oshellwindow")
            if WindowLauncher(file: url) != mode {
                try Data((mode.rawValue + "\n").utf8).write(to: url, options: .withoutOverwriting)
            }
            urls.append(url)
        }
        return urls
    }
}

/// Both apps address a specific bundle; the system's default document handler
/// stays with OShell so previously exported Finder entries keep working.
enum OShellAppPair {
    static let terminalFilename = "oTerm.app"
    static let previousTerminalFilename = "OShell 本地终端.app"
    static let ownsLocalWindows = Bundle.main.object(forInfoDictionaryKey: "OShellOwnsLocalWindows") as? Bool == true

    static func candidateDirectories(
        siblingOf bundleURL: URL = Bundle.main.bundleURL,
        systemApplications: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        userApplications: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ) -> [URL] {
        var result = [URL]()
        var seen = Set<String>()
        for dir in [bundleURL.deletingLastPathComponent(), systemApplications, userApplications] {
            let key = dir.standardizedFileURL.resolvingSymlinksInPath().path
            if seen.insert(key).inserted { result.append(dir) }
        }
        return result
    }

    struct DiscoveredTerminal: Equatable {
        let url: URL
        let version: String
        let build: Int
        let isLegacyName: Bool
    }

    static func validateTerminalBundle(
        _ url: URL,
        identifier: String,
        hostIdentifier: String,
        allowLegacyLauncher: Bool = false
    ) -> DiscoveredTerminal? {
        var infoStat = stat()
        guard lstat(url.path, &infoStat) == 0 else { return nil }
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
              values.isSymbolicLink != true, values.isDirectory == true,
              let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == identifier,
              info["OShellHostBundleIdentifier"] as? String == hostIdentifier,
              info["OShellTestHarness"] == nil,
              allowLegacyLauncher || info["OShellOwnsLocalWindows"] as? Bool == true,
              let rawBuild = info["CFBundleVersion"] as? String,
              let build = Int(rawBuild),
              let execName = info["CFBundleExecutable"] as? String, !execName.isEmpty else { return nil }
        let executableURL = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
        var execStat = stat()
        guard lstat(executableURL.path, &execStat) == 0,
              (execStat.st_mode & S_IFMT) == S_IFREG,
              FileManager.default.isExecutableFile(atPath: executableURL.path) else { return nil }
        let version = info["CFBundleShortVersionString"] as? String ?? "—"
        return DiscoveredTerminal(
            url: url,
            version: version,
            build: build,
            isLegacyName: url.lastPathComponent == previousTerminalFilename
        )
    }

    static func discoverTerminalBundles(
        siblingOf bundleURL: URL = Bundle.main.bundleURL,
        identifier: String,
        hostIdentifier: String,
        systemApplications: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        userApplications: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ) -> [DiscoveredTerminal] {
        var found = [DiscoveredTerminal]()
        var seen = Set<String>()
        for dir in candidateDirectories(siblingOf: bundleURL, systemApplications: systemApplications, userApplications: userApplications) {
            for (name, legacy) in [(terminalFilename, false), (previousTerminalFilename, true)] {
                let candidate = dir.appendingPathComponent(name)
                let resolvedKey = candidate.standardizedFileURL.resolvingSymlinksInPath().path
                guard seen.insert(resolvedKey).inserted else { continue }
                if let valid = validateTerminalBundle(candidate, identifier: identifier, hostIdentifier: hostIdentifier, allowLegacyLauncher: legacy) {
                    found.append(valid)
                }
            }
        }
        return found
    }

    static func supportsPreferencesLauncher(_ hostApp: Bundle) -> Bool {
        hostApp.object(forInfoDictionaryKey: "OShellSupportsPreferencesLauncher") as? Bool == true
    }

    static func peer(terminal: Bool) -> Bundle? {
        guard Bundle.main.object(forInfoDictionaryKey: "OShellTestHarness") == nil,
              let identifier = Bundle.main.object(forInfoDictionaryKey: terminal ? "OShellLocalTerminalBundleIdentifier" : "OShellHostBundleIdentifier") as? String else { return nil }
        if terminal {
            guard let hostID = Bundle.main.bundleIdentifier else { return nil }
            if let discovered = discoverTerminalBundles(identifier: identifier, hostIdentifier: hostID).first,
               let bundle = Bundle(url: discovered.url) {
                return bundle
            }
            if let registered = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
               let valid = validateTerminalBundle(registered, identifier: identifier, hostIdentifier: hostID, allowLegacyLauncher: registered.lastPathComponent == previousTerminalFilename),
               let bundle = Bundle(url: valid.url) {
                return bundle
            }
            return nil
        }
        var urls = candidateDirectories().map { $0.appendingPathComponent("OShell.app") }
        if let registered = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) { urls.append(registered) }
        return urls.compactMap(Bundle.init(url:)).first { bundle in
            bundle.bundleIdentifier == identifier && bundle.object(forInfoDictionaryKey: "OShellTestHarness") == nil
        }
    }

    static func open(_ urls: [URL], in app: Bundle, completion: (() -> Void)? = nil) {
        NSWorkspace.shared.open(urls, withApplicationAt: app.bundleURL, configuration: .init()) { _, error in
            DispatchQueue.main.async {
                if let error { Dialogs.message("打开" + app.bundleURL.deletingPathExtension().lastPathComponent + "失败：" + error.localizedDescription) }
                completion?()
            }
        }
    }

    static func showWorkspace() {
        guard let app = peer(terminal: false) else {
            Dialogs.message("找不到 OShell。请将 OShell.app 与本地终端放在同一文件夹。"); return
        }
        let mode: WindowLauncher = app.object(forInfoDictionaryKey: "OShellLocalTerminalBundleIdentifier") == nil ? .workspace : .focusWorkspace
        guard let request = Bundle.main.url(forResource: mode.rawValue, withExtension: "oshellwindow") else {
            Dialogs.message("缺少工作区启动文件，请重新安装 oTerm。"); return
        }
        open([request], in: app)
    }

    static func showPreferences() {
        guard let app = peer(terminal: false) else {
            Dialogs.message("找不到 OShell。外观、字体、窗口尺寸和更新均在 OShell 的「设置」中统一管理。"); return
        }
        guard supportsPreferencesLauncher(app),
              let request = Bundle.main.url(forResource: WindowLauncher.preferences.rawValue, withExtension: "oshellwindow") else {
            showWorkspace()
            Dialogs.message("当前安装的 OShell 版本较旧，不支持从 oTerm 直接打开设置窗口。已为你打开 OShell，请在菜单栏选择「OShell → 设置…」（⌘,），或升级 OShell 到最新版本。")
            return
        }
        open([request], in: app)
    }
}
