// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OShell contributors

import AppKit
import OShellCore

final class UpdateSettingsView: NSView {
    let repository = NSTextField()
    let automatic = NSButton(checkboxWithTitle: "每天自动检查更新（安装前仍需确认）", target: nil, action: nil)
    let installTerminal = NSButton(checkboxWithTitle: "更新 OShell 时自动下载并更新 oTerm", target: nil, action: nil)
    let manageTerminalButton = NSButton(title: "安装 oTerm", target: nil, action: nil)
    private let terminalStatus = NSTextField(wrappingLabelWithString: "")
    private let terminalProgress = NSProgressIndicator()
    private var stateObserver: NSObjectProtocol?

    init(preferences: Preferences) {
        super.init(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        repository.identifier = .init("updates.repository")
        automatic.identifier = .init("updates.automatic")
        repository.stringValue = preferences.updateRepository.isEmpty ? (Bundle.main.object(forInfoDictionaryKey: "OShellUpdateRepository") as? String ?? "") : preferences.updateRepository
        repository.placeholderString = "owner/repo 或 https://github.com/owner/repo"
        automatic.state = preferences.automaticUpdateChecks ? .on : .off

        installTerminal.identifier = .init("updates.installLocalTerminal")
        installTerminal.state = LocalTerminalUpdate.enabled ? .on : .off

        manageTerminalButton.identifier = .init("updates.manageLocalTerminal")
        manageTerminalButton.bezelStyle = .rounded
        manageTerminalButton.target = self
        manageTerminalButton.action = #selector(manageTerminal)

        terminalStatus.textColor = .secondaryLabelColor
        terminalStatus.font = .systemFont(ofSize: 12)

        terminalProgress.style = .bar
        terminalProgress.isIndeterminate = false
        terminalProgress.minValue = 0
        terminalProgress.maxValue = 1
        terminalProgress.isHidden = true

        let title = NSTextField(labelWithString: "GitHub Pages 更新")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let current = NSTextField(labelWithString: "当前版本：\(version) · 安装包类型：\(UpdateFlavor.current.rawValue)")
        current.textColor = .secondaryLabelColor

        let otermHeader = NSTextField(labelWithString: "oTerm 独立本地终端")
        otermHeader.font = .systemFont(ofSize: 14, weight: .semibold)
        let otermRow = NSStackView(views: [manageTerminalButton, terminalProgress])
        otermRow.orientation = .horizontal
        otermRow.alignment = .centerY
        otermRow.spacing = 12
        let terminalHelp = NSTextField(wrappingLabelWithString: "OShell 与 oTerm 使用独立安装包。开启自动更新后，OShell 升级重启时会自动按需下载并验签安装同版本 oTerm；若 oTerm 正在运行，等它退出后自动替换。主题、字体、窗口尺寸等偏好仍在 OShell 设置中统一管理。")
        terminalHelp.textColor = .secondaryLabelColor
        terminalHelp.font = .systemFont(ofSize: 12)

        let help = NSTextField(wrappingLabelWithString: "从对应仓库的 GitHub Pages 获取签名更新信息，不调用 GitHub API，无需登录或 Token；留空则不检查更新。\n\n维护者需启用 Pages 更新站点。安装包仍从 Releases 下载，下载后会验证签名。安装前确认关闭活动会话，完成后自动重启。会话配置与已保存的密码会保留。")
        help.textColor = .secondaryLabelColor
        help.font = .systemFont(ofSize: 12)

        let separator = NSBox()
        separator.boxType = .separator

        let stack = NSStackView(views: [
            title, current, NSTextField(labelWithString: "更新仓库"), repository, automatic,
            separator,
            otermHeader, terminalStatus, otermRow, installTerminal, terminalHelp,
            help,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(16, after: automatic)
        stack.setCustomSpacing(16, after: terminalHelp)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            repository.widthAnchor.constraint(equalTo: stack.widthAnchor),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            terminalStatus.widthAnchor.constraint(equalTo: stack.widthAnchor),
            terminalProgress.widthAnchor.constraint(equalToConstant: 220),
            terminalHelp.widthAnchor.constraint(equalTo: stack.widthAnchor),
            help.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        stateObserver = NotificationCenter.default.addObserver(
            forName: LocalTerminalUpdate.stateDidChange,
            object: LocalTerminalUpdate.shared,
            queue: .main
        ) { [weak self] _ in
            self?.refreshTerminalState()
        }
        refreshTerminalState()
    }

    deinit {
        if let stateObserver { NotificationCenter.default.removeObserver(stateObserver) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func manageTerminal() {
        let raw = repository.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        LocalTerminalUpdate.shared.installOrUpdateNow(repository: raw, interactive: true)
    }

    private func refreshTerminalState() {
        let updater = LocalTerminalUpdate.shared
        let copies = updater.installedCopies()
        let installed = copies.first
        let hostBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
        var statusLines = [String]()
        if let installed {
            let runningTag = installed.isRunning ? " · 运行中" : ""
            let mismatchTag = (hostBuild > 0 && installed.build != hostBuild) ? "（与当前 OShell build \(hostBuild) 不一致）" : ""
            statusLines.append("本机状态：已安装 oTerm \(installed.version)（build \(installed.build)）\(runningTag)\(mismatchTag)")
            statusLines.append("当前位置：\(installed.url.path)")
            if copies.count > 1 {
                let extra = copies.dropFirst().map(\.url.path).joined(separator: "、")
                statusLines.append("提示：检测到多个 oTerm 副本（另见：\(extra)）；更新将作用于上方当前位置，建议移除多余副本。")
            }
        } else {
            statusLines.append("本机状态：未安装 oTerm（可点击下方按钮在线下载并验签安装）")
        }
        if let message = updater.lastStatusMessage, !message.isEmpty {
            statusLines.append(message)
        }
        if let error = updater.lastErrorMessage, !error.isEmpty {
            statusLines.append("上次操作未完成：\(error)")
        }
        terminalStatus.stringValue = statusLines.joined(separator: "\n")

        switch updater.activity {
        case .idle:
            terminalProgress.isHidden = true
            manageTerminalButton.isEnabled = true
            if installed == nil {
                manageTerminalButton.title = "安装 oTerm"
            } else if hostBuild > 0, let installed, installed.build < hostBuild {
                manageTerminalButton.title = "更新 oTerm"
            } else {
                manageTerminalButton.title = "检查并更新 oTerm"
            }
        case .checking:
            terminalProgress.isHidden = false
            terminalProgress.isIndeterminate = true
            terminalProgress.startAnimation(nil)
            manageTerminalButton.isEnabled = false
            manageTerminalButton.title = "正在检查…"
        case .downloading(let fraction):
            terminalProgress.isHidden = false
            if let fraction {
                terminalProgress.isIndeterminate = false
                terminalProgress.doubleValue = fraction
            } else {
                terminalProgress.isIndeterminate = true
                terminalProgress.startAnimation(nil)
            }
            manageTerminalButton.isEnabled = false
            manageTerminalButton.title = "正在下载…"
        case .installing:
            terminalProgress.isHidden = false
            terminalProgress.isIndeterminate = true
            terminalProgress.startAnimation(nil)
            manageTerminalButton.isEnabled = false
            manageTerminalButton.title = "正在校验并安装…"
        case .waitingForExit:
            terminalProgress.isHidden = true
            manageTerminalButton.isEnabled = true
            manageTerminalButton.title = "等待 oTerm 退出（点击重试）"
        }
    }

    func values(updating original: Preferences) throws -> Preferences {
        var value = original
        let text = repository.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty && automatic.state == .on { throw ModelError.invalid("请先填写更新仓库，或关闭自动检查。") }
        value.updateRepository = text.isEmpty ? "" : try UpdateSource(text).repository
        value.automaticUpdateChecks = automatic.state == .on
        return value
    }
}
