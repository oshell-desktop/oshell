// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import OShellCore

/// Non-sensitive terminal appearance and behavior preferences shared from OShell
/// to standalone oTerm while keeping the encrypted vault locked.
struct LocalTerminalTheme: Codable, Equatable {
    let interface: InterfaceTheme
    let scheme: TerminalColorScheme
    // Older appearance snapshots contain only the interface and palette.
    let fontName: String?
    let fontSize: Double?
    let scrollback: Int?
    let metal: Bool?
    let autoZmodem: Bool?
    let preferColorEmoji: Bool?
    let ambiguousCharactersAreWide: Bool?
    let copyOnSelect: Bool?
    let copyTrimLeadingWhitespace: Bool?
    let copyTrimTrailingWhitespace: Bool?
    let rightClickPaste: Bool?
    let confirmMultilinePaste: Bool?
    let terminalClockEnabled: Bool?
    let terminalClockFullscreenOnly: Bool?
    let terminalClockPosition: TerminalClockPosition?
    let terminalClockFontName: String?
    let terminalClockFontSize: Double?
    let terminalClockColor: String?
    let terminalClockOpacity: Double?
    let terminalAppearance: TerminalAppearance?

    init(_ preferences: Preferences) {
        interface = preferences.interfaceTheme
        scheme = preferences.colorScheme
        fontName = preferences.fontName
        fontSize = preferences.fontSize
        scrollback = preferences.scrollback
        metal = preferences.metal
        autoZmodem = preferences.autoZmodem
        preferColorEmoji = preferences.preferColorEmoji
        ambiguousCharactersAreWide = preferences.ambiguousCharactersAreWide
        copyOnSelect = preferences.copyOnSelect
        copyTrimLeadingWhitespace = preferences.copyTrimLeadingWhitespace
        copyTrimTrailingWhitespace = preferences.copyTrimTrailingWhitespace
        rightClickPaste = preferences.rightClickPaste
        confirmMultilinePaste = preferences.confirmMultilinePaste
        terminalClockEnabled = preferences.terminalClockEnabled
        terminalClockFullscreenOnly = TerminalClockView.fullscreenOnlyPreference
        terminalClockPosition = preferences.terminalClockPosition
        terminalClockFontName = preferences.terminalClockFontName
        terminalClockFontSize = preferences.terminalClockFontSize
        terminalClockColor = preferences.terminalClockColor
        terminalClockOpacity = preferences.terminalClockOpacity
        terminalAppearance = preferences.terminalAppearance
    }

    static let changed = Notification.Name("app.oshell.localTerminalThemeChanged")
    static var hostDomain: String {
        Bundle.main.object(forInfoDictionaryKey: "OShellHostBundleIdentifier") as? String ?? Bundle.main.bundleIdentifier ?? "app.oshell.mac"
    }
    static var domain: String { hostDomain + ".terminal-appearance" }
    private static let key = "activeTheme.v1" as CFString
    private static let localMultilinePasteOverrideKey = "localConfirmMultilinePasteOverride.v1" as CFString

    static func localConfirmMultilinePasteOverride() -> Bool? {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(localMultilinePasteOverrideKey, domain as CFString) as? Bool
    }

    static func persistLocalConfirmMultilinePaste(_ enabled: Bool) {
        CFPreferencesSetAppValue(localMultilinePasteOverrideKey, enabled as CFBoolean, domain as CFString)
        _ = CFPreferencesAppSynchronize(domain as CFString)
        notifySettingsChanged()
    }

    static func notifySettingsChanged() {
        DistributedNotificationCenter.default().postNotificationName(changed, object: domain, userInfo: nil, deliverImmediately: true)
    }

    static func read() -> Self? {
        CFPreferencesAppSynchronize(domain as CFString)
        guard let data = CFPreferencesCopyAppValue(key, domain as CFString) as? Data,
              let theme = try? JSONDecoder().decode(Self.self, from: data),
              (try? theme.scheme.validate()) != nil else { return nil }
        return theme
    }

    private static var lastPublished: Self?
    static func publish(_ preferences: Preferences, explicitSettingsSave: Bool = false) {
        let theme = Self(preferences)
        var shouldNotify = false
        if explicitSettingsSave {
            if localConfirmMultilinePasteOverride() != nil {
                CFPreferencesSetAppValue(localMultilinePasteOverrideKey, nil, domain as CFString)
                _ = CFPreferencesAppSynchronize(domain as CFString)
            }
            shouldNotify = true
        }
        if theme != lastPublished || explicitSettingsSave {
            if read() != theme {
                guard let data = try? JSONEncoder().encode(theme) else { return }
                CFPreferencesSetAppValue(key, data as CFData, domain as CFString)
                guard CFPreferencesAppSynchronize(domain as CFString) else { return }
                shouldNotify = true
            }
            lastPublished = theme
        }
        if shouldNotify { notifySettingsChanged() }
    }

    func apply(to preferences: inout Preferences) {
        preferences.interfaceTheme = interface
        preferences.colorSchemeID = scheme.id
        preferences.customColorSchemes = TerminalColorScheme.presets.contains(where: { $0.id == scheme.id }) ? [] : [scheme]
        if let fontName { preferences.fontName = fontName }
        if let fontSize, (10...26).contains(fontSize) { preferences.fontSize = fontSize }
        if let scrollback, Preferences.scrollbackRange.contains(scrollback) { preferences.scrollback = scrollback }
        if let metal { preferences.metal = metal }
        if let autoZmodem { preferences.autoZmodem = autoZmodem }
        if let preferColorEmoji { preferences.preferColorEmoji = preferColorEmoji }
        if let ambiguousCharactersAreWide { preferences.ambiguousCharactersAreWide = ambiguousCharactersAreWide }
        if let copyOnSelect { preferences.copyOnSelect = copyOnSelect }
        if let copyTrimLeadingWhitespace { preferences.copyTrimLeadingWhitespace = copyTrimLeadingWhitespace }
        if let copyTrimTrailingWhitespace { preferences.copyTrimTrailingWhitespace = copyTrimTrailingWhitespace }
        if let rightClickPaste { preferences.rightClickPaste = rightClickPaste }
        if let confirmMultilinePaste { preferences.confirmMultilinePaste = confirmMultilinePaste }
        if let localOverride = Self.localConfirmMultilinePasteOverride() { preferences.confirmMultilinePaste = localOverride }
        if let terminalClockEnabled { preferences.terminalClockEnabled = terminalClockEnabled }
        if let terminalClockPosition { preferences.terminalClockPosition = terminalClockPosition }
        if let terminalClockFontName { preferences.terminalClockFontName = terminalClockFontName }
        if let terminalClockFontSize { preferences.terminalClockFontSize = terminalClockFontSize }
        if let terminalClockColor { preferences.terminalClockColor = terminalClockColor }
        if let terminalClockOpacity { preferences.terminalClockOpacity = terminalClockOpacity }
        if let terminalAppearance, (try? terminalAppearance.validate()) != nil { preferences.terminalAppearance = terminalAppearance }
        preferences.clampClockStyle()
    }
}
