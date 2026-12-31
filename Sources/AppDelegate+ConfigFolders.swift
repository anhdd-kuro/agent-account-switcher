import AppKit
import Foundation

extension AppDelegate {
    private var defaultCodexHome: URL {
        if let home = ProcessInfo.processInfo.environment["CODEX_HOME"], home.hasPrefix("/") {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }

    func configFolders(_ provider: ConfigFolders.Provider) -> [URL] {
        guard !demoMode else { return [] }
        let excluding: [URL]
        switch provider {
        case .codex: excluding = [defaultCodexHome]
        case .claude: excluding = []
        case .antigravity: excluding = [AntigravityCLI.defaultGeminiDirectory()]
        }
        return ConfigFolders.all(provider, manual: preferences.configFolders(provider), excluding: excluding)
    }

    func refreshAntigravity() {
        antigravity.refresh(folders: configFolders(.antigravity))
    }

    /// Folders that neither the active session nor the Personal and Team profiles already cover.
    var extraClaudeFolders: [URL] {
        let covered = Set(([currentClaudeDirectory] + ClaudeUsageImport.Account.allCases.compactMap(preferences.savedClaudeDirectory))
            .map(ConfigFolders.identity))
        return configFolders(.claude).filter { !covered.contains(ConfigFolders.identity($0)) }
    }

    /// Accounts read from extra folders, once each and never repeating a profile shown above them.
    var claudeFolderAccounts: [ClaudeFolderAccount] {
        var seen = Set((claude.accounts + ClaudeUsageImport.Account.allCases.compactMap(preferences.savedClaudeProfile)).map(\.id))
        return extraClaudeFolders.compactMap { claudeFolderReadings[$0] }.filter { seen.insert($0.account.id).inserted }
    }

    func storeClaudeFolderResults(_ results: [(URL, Result<ClaudeFolderAccount?, ClaudeError>)]) -> [String] {
        var errors: [String] = []
        for (folder, result) in results {
            switch result {
            case .success(nil):
                claudeFolderReadings[folder] = nil
            case .success(let reading?):
                // The first folder signed in to a free Personal or Team slot can also be switched to.
                if let slot = ClaudeUsageImport.Account(subscription: reading.account.plan), slot != activeClaudeQuotaAccount,
                   reading.account.id != claude.active?.id, preferences.savedClaudeDirectory(for: slot) == nil {
                    preferences.rememberClaudeDirectory(folder, for: slot, profile: reading.account)
                    if let usage = reading.usage {
                        try? ClaudeUsageImport.store(usage, for: slot)
                        claudeSavedUsage[slot] = usage
                    }
                    claudeFolderReadings[folder] = nil
                    continue
                }
                var next = reading
                if next.usage == nil, let previous = claudeFolderReadings[folder], previous.account.id == next.account.id {
                    next.usage = previous.usage
                }
                claudeFolderReadings[folder] = next
            case .failure(let error):
                errors.append("\(folder.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return errors
    }

    func showConfigFolders(_ provider: ConfigFolders.Provider, from anchor: NSView?) {
        guard !demoMode, let anchor else { return }
        let width: CGFloat = 292
        let theme = PanelTheme.current(for: anchor.effectiveAppearance)
        let manual = Set(preferences.configFolders(provider).map(ConfigFolders.identity))
        let found = Set(ConfigFolders.discovered(provider).map(ConfigFolders.identity))
        // Keep missing manual folders in the list so they can be removed.
        let missing = preferences.configFolders(provider).filter { !ConfigFolders.isDirectory($0) }
        var rows = (configFolders(provider) + missing).map { folder -> NSView in
            let row = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: width, height: 22))
            let path = (folder.path as NSString).abbreviatingWithTildeInPath
            var textWidth = width
            let identity = ConfigFolders.identity(folder)
            if manual.contains(identity), !found.contains(identity) {
                let remove = GlassButton(title: "Remove", style: .text(theme.text(.red)), theme: theme, height: 22, fontSize: 11.5,
                                         accessibilityLabel: "Remove \(path)") { [weak self] in
                    guard let self else { return }
                    self.preferences.setConfigFolders(self.preferences.configFolders(provider).filter { ConfigFolders.identity($0) != identity }, for: provider)
                    self.dismissSettingsPopover()
                    self.reloadConfigFolders(provider)
                }
                textWidth -= remove.frame.width + 8
                row.place(remove, x: width - remove.frame.width, y: 0)
            }
            let label = makeLabel(path, size: 12, color: theme.primaryText)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = folder.path
            row.place(label, x: 0, y: 3, width: textWidth)
            return row
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        field.setAccessibilityLabel("Config folder")
        field.placeholderString = "~/\(provider.defaultName)-work"
        rows.append(field)
        showSettingsPopover(from: anchor, title: "\(provider.displayName) config folders", rows: rows,
                            primary: "Add", cancel: "Close") { [weak self] in
            guard let self else { return nil }
            guard let folder = ConfigFolders.expand(field.stringValue) else { return "Enter a full path or one that starts with ~/." }
            guard ConfigFolders.isDirectory(folder) else { return "This folder does not exist." }
            let defaultFolder: URL
            switch provider {
            case .codex: defaultFolder = self.defaultCodexHome
            case .claude: defaultFolder = self.currentClaudeDirectory
            case .antigravity: defaultFolder = AntigravityCLI.defaultGeminiDirectory()
            }
            let covered = self.configFolders(provider) + [defaultFolder]
            guard !covered.map(ConfigFolders.identity).contains(ConfigFolders.identity(folder)) else { return "This folder is already loaded." }
            self.preferences.setConfigFolders(self.preferences.configFolders(provider) + [folder], for: provider)
            self.reloadConfigFolders(provider)
            return nil
        }
    }

    private func reloadConfigFolders(_ provider: ConfigFolders.Provider) {
        switch provider {
        case .codex: refreshAccounts(force: true, includeSavedQuota: true)
        case .claude: refreshClaudeQuotas(force: true)
        case .antigravity: refreshAntigravity()
        }
        refreshUI()
    }
}
