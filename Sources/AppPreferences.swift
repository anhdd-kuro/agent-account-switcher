import Foundation

enum UsageDisplayMode: String {
    case fiveHour
    case weekly
    case both
    case off
}

enum ToolbarDisplayStyle: String {
    case detailed
    case compact
}

final class AppPreferences {
    private let labelsDefaultsKey = "accountDisplayLabels"
    private let claudeLabelsDefaultsKey = "claudeDisplayLabels"
    private let cursorLabelDefaultsKey = "cursorDisplayLabel"
    private let remindersEnabledDefaultsKey = "usageReminderEnabled"
    private let reminderThresholdDefaultsKey = "usageReminderThreshold"
    private let confirmBeforeSwitchingDefaultsKey = "confirmBeforeSwitching"
    private let refreshIntervalDefaultsKey = "refreshIntervalSeconds"
    private let idleRefreshIntervalDefaultsKey = "idleRefreshIntervalSeconds"
    private let toolbarDisplayStyleDefaultsKey = "toolbarDisplayStyle"
    private var labelsCache: [String: String]?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var remindersEnabled: Bool {
        get {
            if defaults.object(forKey: remindersEnabledDefaultsKey) == nil {
                return true
            }
            return defaults.bool(forKey: remindersEnabledDefaultsKey)
        }
        set {
            defaults.set(newValue, forKey: remindersEnabledDefaultsKey)
        }
    }
    var reminderThreshold: Int {
        get {
            let stored = defaults.integer(forKey: reminderThresholdDefaultsKey)
            return stored == 0 ? 10 : max(1, min(99, stored))
        }
        set {
            defaults.set(max(1, min(99, newValue)), forKey: reminderThresholdDefaultsKey)
        }
    }
    var confirmBeforeSwitching: Bool {
        get {
            defaults.bool(forKey: confirmBeforeSwitchingDefaultsKey)
        }
        set {
            defaults.set(newValue, forKey: confirmBeforeSwitchingDefaultsKey)
        }
    }
    var activeRefreshInterval: Int {
        get {
            let stored = defaults.integer(forKey: refreshIntervalDefaultsKey)
            return stored == 0 ? 5 : normalizedRefreshInterval(stored)
        }
        set {
            defaults.set(normalizedRefreshInterval(newValue), forKey: refreshIntervalDefaultsKey)
        }
    }
    var idleRefreshInterval: Int {
        get {
            let stored = defaults.integer(forKey: idleRefreshIntervalDefaultsKey)
            return stored == 0 ? 30 : normalizedRefreshInterval(stored)
        }
        set {
            defaults.set(normalizedRefreshInterval(newValue), forKey: idleRefreshIntervalDefaultsKey)
        }
    }
    var usageMode: UsageDisplayMode {
        get {
            UsageDisplayMode(rawValue: defaults.string(forKey: "usageDisplayMode") ?? "") ?? .fiveHour
        }
        set {
            defaults.set(newValue.rawValue, forKey: "usageDisplayMode")
        }
    }

    var claudeUsageMode: UsageDisplayMode {
        get { UsageDisplayMode(rawValue: defaults.string(forKey: "claudeUsageDisplayMode") ?? "") ?? .fiveHour }
        set { defaults.set(newValue.rawValue, forKey: "claudeUsageDisplayMode") }
    }

    var selectedClaudeDirectory: URL? {
        get { claudeDirectory(from: defaults.string(forKey: "claudeSelectedDirectory")) }
        set { defaults.set(newValue?.standardizedFileURL.path, forKey: "claudeSelectedDirectory") }
    }

    var claudeTerminalProfileEnabled: Bool {
        get { defaults.bool(forKey: "claudeTerminalProfileEnabled") }
        set { defaults.set(newValue, forKey: "claudeTerminalProfileEnabled") }
    }

    func savedClaudeDirectory(for account: ClaudeUsageImport.Account) -> URL? {
        claudeDirectory(from: defaults.string(forKey: "claudeDirectory.\(account.rawValue)"))
    }

    func savedClaudeProfile(for account: ClaudeUsageImport.Account) -> ClaudeAccountSummary? {
        guard let data = defaults.data(forKey: "claudeProfile.\(account.rawValue)") else { return nil }
        return try? PropertyListDecoder().decode(ClaudeAccountSummary.self, from: data)
    }

    func rememberClaudeDirectory(_ directory: URL, for account: ClaudeUsageImport.Account, profile: ClaudeAccountSummary? = nil) {
        let standardized = directory.standardizedFileURL
        for other in ClaudeUsageImport.Account.allCases where other != account && savedClaudeDirectory(for: other) == standardized {
            defaults.removeObject(forKey: "claudeDirectory.\(other.rawValue)")
            defaults.removeObject(forKey: "claudeProfile.\(other.rawValue)")
        }
        defaults.set(standardized.path, forKey: "claudeDirectory.\(account.rawValue)")
        if let profile, let data = try? PropertyListEncoder().encode(profile) {
            defaults.set(data, forKey: "claudeProfile.\(account.rawValue)")
        }
    }

    private func claudeDirectory(from path: String?) -> URL? {
        guard let path, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    func showsClaudeQuotaInMenuBar(_ account: ClaudeUsageImport.Account, isKnown: Bool) -> Bool {
        defaults.object(forKey: "claudeMenuBarQuota.\(account.rawValue)") as? Bool ?? isKnown
    }

    func setClaudeQuotaInMenuBar(_ shows: Bool, for account: ClaudeUsageImport.Account) {
        defaults.set(shows, forKey: "claudeMenuBarQuota.\(account.rawValue)")
    }

    func showsCodexQuotaInMenuBar(_ email: String) -> Bool {
        !hiddenCodexMenuBarEmails.contains(email.lowercased())
    }

    func setCodexQuotaInMenuBar(_ shows: Bool, for email: String) {
        var hidden = hiddenCodexMenuBarEmails
        if shows { hidden.remove(email.lowercased()) } else { hidden.insert(email.lowercased()) }
        defaults.set(hidden.sorted(), forKey: "codexMenuBarHiddenAccounts")
    }

    private var hiddenCodexMenuBarEmails: Set<String> {
        Set(defaults.stringArray(forKey: "codexMenuBarHiddenAccounts") ?? [])
    }

    func showsClaudeFolderInMenuBar(_ id: String) -> Bool { !hiddenClaudeFolderIDs.contains(id) }

    func setClaudeFolderInMenuBar(_ shows: Bool, for id: String) {
        var hidden = hiddenClaudeFolderIDs
        if shows { hidden.remove(id) } else { hidden.insert(id) }
        defaults.set(hidden.sorted(), forKey: "claudeMenuBarHiddenFolderAccounts")
    }

    private var hiddenClaudeFolderIDs: Set<String> {
        Set(defaults.stringArray(forKey: "claudeMenuBarHiddenFolderAccounts") ?? [])
    }

    var showsOpenCodeInMenuBar: Bool {
        get { defaults.bool(forKey: "openCodeMenuBarQuota") }
        set { defaults.set(newValue, forKey: "openCodeMenuBarQuota") }
    }

    var antigravityDisplayLabels: [String: String] {
        get { defaults.dictionary(forKey: "antigravityDisplayLabels") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "antigravityDisplayLabels") }
    }

    func showsAntigravityInMenuBar(id: String) -> Bool {
        menuBarAntigravityIDs.contains(id)
    }

    func setAntigravityInMenuBar(_ shows: Bool, for id: String) {
        var ids = menuBarAntigravityIDs
        if shows { ids.insert(id) } else { ids.remove(id) }
        defaults.set(ids.sorted(), forKey: "antigravityMenuBarAccounts")
    }

    var menuBarAntigravityIDs: Set<String> {
        Set(defaults.stringArray(forKey: "antigravityMenuBarAccounts") ?? [])
    }

    /// Folders the user added; the usual names are found without being saved.
    func configFolders(_ provider: ConfigFolders.Provider) -> [URL] {
        (defaults.stringArray(forKey: "configFolders.\(provider.rawValue)") ?? []).compactMap { ConfigFolders.expand($0) }
    }

    func setConfigFolders(_ folders: [URL], for provider: ConfigFolders.Provider) {
        defaults.set(folders.map(\.path), forKey: "configFolders.\(provider.rawValue)")
    }

    var toolbarDisplayStyle: ToolbarDisplayStyle {
        get {
            ToolbarDisplayStyle(rawValue: defaults.string(forKey: toolbarDisplayStyleDefaultsKey) ?? "") ?? .detailed
        }
        set {
            defaults.set(newValue.rawValue, forKey: toolbarDisplayStyleDefaultsKey)
        }
    }
    private func normalizedRefreshInterval(_ seconds: Int) -> Int {
        [5, 15, 30, 60].contains(seconds) ? seconds : 5
    }

    func displayLabel(for account: CodexAccount) -> String {
        customLabel(forEmail: account.email) ?? defaultLabel(forEmail: account.email)
    }

    func defaultLabel(forEmail email: String) -> String {
        if let first = email.first(where: { $0.isLetter || $0.isNumber }) {
            return String(first).uppercased()
        }
        return "A"
    }

    /// The menu bar shows one character; the full alias appears in the panel.
    func shortLabel(_ alias: String) -> String {
        defaultLabel(forEmail: alias)
    }

    func compactEmail(_ email: String, maximumLength: Int = 18) -> String {
        guard email.count > maximumLength else { return email }
        return String(email.prefix(maximumLength - 3)) + "..."
    }

    func customLabel(forEmail email: String) -> String? {
        accountLabels()[email]
    }

    func setCustomLabel(_ label: String, forEmail email: String) {
        var labels = accountLabels()
        labels[email] = label
        defaults.set(labels, forKey: labelsDefaultsKey)
        labelsCache = labels
    }

    func clearCustomLabel(forEmail email: String) {
        var labels = accountLabels()
        labels.removeValue(forKey: email)
        defaults.set(labels, forKey: labelsDefaultsKey)
        labelsCache = labels
    }

    func accountLabels() -> [String: String] {
        if let labelsCache { return labelsCache }
        let labels = defaults.dictionary(forKey: labelsDefaultsKey) as? [String: String] ?? [:]
        labelsCache = labels
        return labels
    }

    var claudeDisplayLabels: [String: String] {
        get { defaults.dictionary(forKey: claudeLabelsDefaultsKey) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: claudeLabelsDefaultsKey) }
    }

    var cursorDisplayLabel: String? {
        get { defaults.string(forKey: cursorLabelDefaultsKey) }
        set { defaults.set(newValue, forKey: cursorLabelDefaultsKey) }
    }
}
