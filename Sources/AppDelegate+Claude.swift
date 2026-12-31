import AppKit
import Foundation

struct ClaudeProfileRequest: Equatable {
    let id = UUID()
    let account: ClaudeUsageImport.Account
    let directory: URL
    let openInTerminal: Bool
    var loginDeadline: Date?

    var progressText: String {
        if loginDeadline != nil { return "Signing in…" }
        return openInTerminal ? "Opening…" : "Switching…"
    }
}

extension AppDelegate {
    var currentClaudeDirectory: URL {
        claude.configurationDirectory ?? ClaudeStatusline.configurationDirectory()
    }

    func refreshClaudeUsage() {
        guard !demoMode, let executable = Bundle.main.executableURL?.path else { return }
        checkPendingClaudeProfile()
        if claude.lastUpdatedAt != nil && claude.lastError == nil {
            let identity = claude.active?.id
            if didReadClaudeUsageIdentity && identity != lastClaudeUsageIdentity {
                claudeUsageIdentityChangedAt = Date()
                claudeUsage = nil
            }
            didReadClaudeUsageIdentity = true
            lastClaudeUsageIdentity = identity
        }
        guard !isReadingClaudeUsage else { return }
        isReadingClaudeUsage = true
        let revision = claudeUsageConfigurationRevision
        let directory = currentClaudeDirectory
        let active = activeClaudeQuotaAccount
        let savedDirectories = Dictionary(uniqueKeysWithValues: ClaudeUsageImport.Account.allCases.compactMap { account -> (ClaudeUsageImport.Account, URL)? in
            guard account != active, let saved = preferences.savedClaudeDirectory(for: account),
                  saved.resolvingSymlinksInPath().path != directory.resolvingSymlinksInPath().path else { return nil }
            return (account, saved)
        })
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let installed = ClaudeCLI.executable() != nil
            let connected = ClaudeStatusline.isConnected(executable: executable, settings: ClaudeStatusline.settingsURL(in: directory))
            let reading = connected ? ClaudeStatusline.latest(cache: ClaudeStatusline.cacheURL(in: directory)) : nil
            let savedUsage = Dictionary(uniqueKeysWithValues: ClaudeUsageImport.Account.allCases.compactMap { account in
                let previous = savedDirectories[account].flatMap { saved in
                    ClaudeStatusline.isConnected(executable: executable, settings: ClaudeStatusline.settingsURL(in: saved))
                        ? ClaudeStatusline.latest(cache: ClaudeStatusline.cacheURL(in: saved)) : nil
                }
                return [ClaudeUsageImport.latest(for: account), previous].compactMap { $0 }
                    .max { $0.observedAt < $1.observedAt }.map { (account, $0) }
            })
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isReadingClaudeUsage = false
                guard revision == self.claudeUsageConfigurationRevision else {
                    self.refreshClaudeUsage()
                    return
                }
                let available = installed || connected
                let usage = reading.flatMap { reading in
                    self.lastClaudeUsageIdentity != nil && reading.observedAt >= (self.claudeUsageIdentityChangedAt ?? .distantPast)
                        ? reading : nil
                }
                guard available != self.claudeAvailableForUsage || connected != self.claudeUsageConnected
                    || usage != self.claudeUsage || savedUsage != self.claudeSavedUsage else { return }
                self.claudeAvailableForUsage = available
                self.claudeUsageConnected = connected
                self.claudeUsage = usage
                self.claudeSavedUsage = savedUsage
                self.refreshUI()
            }
        }
    }

    func refreshClaudeQuotas(force: Bool = false) {
        guard !demoMode, !isRefreshingClaudeQuota, RefreshPolicy.shouldRefresh(
            lastRefresh: lastClaudeQuotaRefreshStartedAt,
            ttl: claudeQuotaRefreshInterval,
            force: force
        ) else { return }
        let profiles = ClaudeUsageImport.Account.allCases.compactMap { account -> (ClaudeUsageImport.Account, URL, String?)? in
            guard let directory = preferences.savedClaudeDirectory(for: account) else { return nil }
            return (account, directory, preferences.savedClaudeProfile(for: account)?.id)
        }
        let folders = extraClaudeFolders
        guard !profiles.isEmpty || !folders.isEmpty, let executable = ClaudeCLI.executable() else { return }
        lastClaudeQuotaRefreshStartedAt = Date()
        isRefreshingClaudeQuota = true
        if force { claudeQuotaRefreshError = nil }
        refreshUI()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let supported = ClaudeCLI.canReadQuota(using: executable)
            var results: [(ClaudeUsageImport.Account, URL, String?, Result<ClaudeUsageReading, ClaudeError>)] = []
            var folderResults: [(URL, Result<ClaudeFolderAccount?, ClaudeError>)] = []
            if supported {
                // One list, so profiles and extra folders share the same limit.
                enum Reading {
                    case profile(ClaudeUsageImport.Account, URL, String?, Result<ClaudeUsageReading, ClaudeError>)
                    case folder(URL, Result<ClaudeFolderAccount?, ClaudeError>)
                }
                let jobs: [() -> Reading] = profiles.map { account, directory, identity in
                    { .profile(account, directory, identity, ClaudeCLI.readQuota(using: executable, account: account,
                                                                                 directory: directory, expectedIdentity: identity)) }
                } + folders.map { folder in { .folder(folder, ClaudeCLI.readFolder(using: executable, directory: folder)) } }
                for reading in jobs.concurrentMap(limit: RefreshPolicy.quotaLimit, { $0() }) {
                    switch reading {
                    case .profile(let account, let directory, let identity, let result): results.append((account, directory, identity, result))
                    case .folder(let folder, let result): folderResults.append((folder, result))
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isRefreshingClaudeQuota = false
                guard supported || force else {
                    self.refreshUI()
                    return
                }
                var errors = supported ? [] : [ClaudeCLI.quotaVersionRequirement]
                for (account, directory, identity, result) in results {
                    guard self.preferences.savedClaudeDirectory(for: account) == directory,
                          self.preferences.savedClaudeProfile(for: account)?.id == identity else { continue }
                    do {
                        let reading = try result.get()
                        try ClaudeUsageImport.store(reading, for: account)
                        self.claudeSavedUsage[account] = reading
                    } catch {
                        errors.append("\(account.rawValue.capitalized): \(error.localizedDescription)")
                    }
                }
                errors += self.storeClaudeFolderResults(folderResults)
                self.claudeQuotaRefreshError = errors.isEmpty ? nil : errors.joined(separator: "\n")
                // Discard a cache read that may have started before the new reports were stored.
                self.claudeUsageConfigurationRevision += 1
                self.refreshClaudeUsage()
                self.refreshUI()
            }
        }
    }

    var activeClaudeQuotaAccount: ClaudeUsageImport.Account? {
        claude.active.flatMap { ClaudeUsageImport.Account(subscription: $0.plan) }
    }

    private func claudeDirectory(for account: ClaudeUsageImport.Account) -> URL {
        let active = activeClaudeQuotaAccount
        let current = currentClaudeDirectory.standardizedFileURL
        if active == account { return current }
        if let saved = preferences.savedClaudeDirectory(for: account),
           active == nil || saved.resolvingSymlinksInPath().path != current.resolvingSymlinksInPath().path { return saved }
        return account.defaultConfigDirectory(active: active, current: current, home: FileManager.default.homeDirectoryForCurrentUser)
    }

    func requestClaudeProfile(_ account: ClaudeUsageImport.Account, openInTerminal: Bool = false) {
        guard !demoMode else { return }
        if let pending = pendingClaudeProfile {
            guard !openInTerminal, pending.account == account, pending.loginDeadline != nil else { return }
            pendingClaudeProfile = nil
            dismissSettingsPopover()
            refreshUI()
            return
        }
        guard openInTerminal || account != activeClaudeQuotaAccount else { return }
        let directory = claudeDirectory(for: account)
        if let active = activeClaudeQuotaAccount, active != account,
           directory.resolvingSymlinksInPath() == currentClaudeDirectory.resolvingSymlinksInPath() {
            showAlert(title: "Claude profile", message: "Personal and Team need separate Claude Code config folders.")
            return
        }
        pendingClaudeProfile = ClaudeProfileRequest(account: account, directory: directory, openInTerminal: openInTerminal)
        dismissSettingsPopover()
        refreshUI()
        checkPendingClaudeProfile()
    }

    private func checkPendingClaudeProfile() {
        guard !isCheckingClaudeProfile, let request = pendingClaudeProfile else { return }
        if let deadline = request.loginDeadline, Date() >= deadline {
            pendingClaudeProfile = nil
            refreshUI()
            showAlert(title: "Claude sign-in", message: "Claude Code sign-in timed out. Click the account row to try again.")
            return
        }
        isCheckingClaudeProfile = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = ClaudeCLI.authStatus(configurationDirectory: request.directory)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isCheckingClaudeProfile = false
                guard self.pendingClaudeProfile == request else {
                    self.checkPendingClaudeProfile()
                    return
                }
                self.finishClaudeProfileCheck(request, result: result)
            }
        }
    }

    private func finishClaudeProfileCheck(_ request: ClaudeProfileRequest, result: Result<ClaudeAccountSummary?, ClaudeError>) {
        switch result {
        case .success(let account?) where ClaudeUsageImport.Account(subscription: account.plan) == request.account:
            if request.openInTerminal {
                launchVerifiedClaudeProfile(request, account: account)
            } else {
                selectVerifiedClaudeProfile(request, account: account)
            }
        case .success(nil) where request.loginDeadline == nil:
            do {
                try ClaudeCLI.openLoginTerminal(email: nil, configurationDirectory: request.directory)
                pendingClaudeProfile?.loginDeadline = Date().addingTimeInterval(300)
                refreshUI()
            } catch {
                pendingClaudeProfile = nil
                refreshUI()
                showAlert(title: "Claude sign-in", message: error.localizedDescription)
            }
        case .success(nil):
            break
        case .success:
            pendingClaudeProfile = nil
            refreshUI()
            showAlert(title: "Claude profile", message: "Sign in to Claude \(request.account.rawValue.capitalized) in \(request.directory.path).")
        case .failure where request.loginDeadline != nil:
            break
        case .failure(let error):
            pendingClaudeProfile = nil
            refreshUI()
            showAlert(title: "Claude profile", message: error.localizedDescription)
        }
    }

    private func launchVerifiedClaudeProfile(_ request: ClaudeProfileRequest, account: ClaudeAccountSummary) {
        pendingClaudeProfile?.loginDeadline = nil
        isCheckingClaudeProfile = true
        refreshUI()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let launch = Result { try ClaudeCLI.openProfileTerminal(request.account, configurationDirectory: request.directory) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isCheckingClaudeProfile = false
                if case .failure(let error) = launch {
                    self.pendingClaudeProfile = nil
                    self.refreshUI()
                    self.showAlert(title: "Claude profile", message: error.localizedDescription)
                    return
                }
                self.selectVerifiedClaudeProfile(request, account: account)
                self.closeAccountPanel()
            }
        }
    }

    private func selectVerifiedClaudeProfile(_ request: ClaudeProfileRequest, account: ClaudeAccountSummary) {
        pendingClaudeProfile = nil
        if currentClaudeDirectory != request.directory || claude.active?.id != account.id {
            claudeUsage = nil
            claudeUsageConnected = false
            claudeUsageConfigurationRevision += 1
            didReadClaudeUsageIdentity = false
            claudeUsageIdentityChangedAt = nil
        }
        preferences.selectedClaudeDirectory = request.directory
        claude.selectConfiguration(request.directory, verified: account)
    }

    func claudeQuota(for account: ClaudeUsageImport.Account) -> ClaudeUsageReading? {
        let active = account == activeClaudeQuotaAccount ? claudeUsage : nil
        return [claudeSavedUsage[account], active].compactMap { $0 }.max { $0.observedAt < $1.observedAt }
    }

    func showClaudeQuotaSettings(from anchor: NSView?) {
        guard let anchor else { return }
        let width: CGFloat = 340
        let theme = PanelTheme.current(for: anchor.effectiveAppearance)
        let active = activeClaudeQuotaAccount
        let enabled = preferences.claudeUsageMode != .off
        // Without the terminal link, choosing a profile only changes which quota the app reads.
        let linked = preferences.claudeTerminalProfileEnabled
        let activeLabel = linked ? "Active" : "Showing"
        var rows = ClaudeUsageImport.Account.allCases.map { account -> NSView in
            let reading = claudeQuota(for: account)
            let name = account.rawValue.capitalized
            let request = pendingClaudeProfile.flatMap { $0.account == account ? $0 : nil }
            let signingIn = request?.loginDeadline != nil
            let title = request.map { "\(name) · \($0.progressText)" } ?? (account == active ? "\(name) · \(activeLabel)" : name)
            let rowWidth = width - 28
            let row = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: rowWidth, height: reading == nil ? 39 : 55))
            let shows = showsClaudeInMenuBar(account)
            let toggle = ToggleSwitch(isOn: enabled && shows, theme: theme, accessibilityLabel: "Show Claude \(name) quota in menu bar") { [weak self] in
                guard let self else { return }
                self.preferences.setClaudeQuotaInMenuBar(!self.showsClaudeInMenuBar(account), for: account)
                self.refreshUI()
            }
            toggle.isEnabled = enabled
            toggle.alphaValue = enabled ? 1 : 0.5
            let switchX = rowWidth - toggle.frame.width
            row.place(toggle, x: switchX, y: 0)
            let caption = makeLabel("Show in menu bar", size: 11, color: theme.secondaryText)
            let captionX = switchX - caption.frame.width - 8
            row.place(caption, x: captionX, y: 3)
            let nameLabel = makeLabel(title, size: 12, weight: .semibold, color: theme.primaryText)
            if claudeAvailableForUsage, signingIn || account != active && pendingClaudeProfile == nil {
                let profileRow = TileView(frame: NSRect(x: -4, y: 0, width: captionX - 4, height: 20), fill: .clear,
                                          cornerRadius: 5, hoverFill: theme.tileHoverFill,
                                          accessibilityLabel: signingIn ? "Cancel Claude sign-in" : "\(linked ? "Switch to" : "Show") Claude \(name)") { [weak self] in
                    self?.requestClaudeProfile(account)
                }
                profileRow.toolTip = signingIn ? "Cancel the pending profile change"
                    : (linked ? "Use Claude \(name) here and in linked terminals" : "Show Claude \(name) quota")
                profileRow.place(nameLabel, x: 4, y: 2, width: profileRow.frame.width - 8)
                row.addSubview(profileRow)
            } else {
                row.place(nameLabel, x: 0, y: 2, width: captionX - 8)
            }
            let windows = [("5h", reading?.fiveHour), ("7d", reading?.weekly)].compactMap { label, window -> String? in
                guard let window else { return nil }
                let reset = MenuBarGlyph.relativeReset(window.resetAt).map { " · \($0)" } ?? ""
                return "\(label) \(window.remainingPercent)%\(reset)"
            }
            let detail = windows.isEmpty ? "Quota unavailable" : windows.joined(separator: "  |  ")
            row.place(makeLabel(detail, size: 11, color: theme.secondaryText), x: 0, y: 21, width: rowWidth)
            if let reading {
                let time = reading.observedAt.formatted(date: .numeric, time: .shortened)
                row.place(makeLabel("Updated \(time)", size: 10.5, color: theme.secondaryText), x: 0, y: 37, width: rowWidth)
            }
            return row
        }
        if !linked, claudeAvailableForUsage {
            rows.append(claudeTerminalLinkHint(width: width - 28, theme: theme, anchor: anchor))
        }
        let copyAction: (title: String, run: () -> Void)? = claudeAvailableForUsage ? ("Import quota…", { [weak self, weak anchor] in
            self?.showClaudeUsageImport(from: anchor)
        }) : nil
        showSettingsPopover(from: anchor, title: "Claude Usage & Resets", width: width, rows: rows,
                             primary: "Open Claude Usage", cancel: "Close", extra: copyAction) { [weak self] in
            self?.openClaudeUsage()
            return nil
        }
    }

    /// Tells the user that terminals ignore the selection until the link is on, with a shortcut to it.
    private func claudeTerminalLinkHint(width: CGFloat, theme: PanelTheme, anchor: NSView) -> NSView {
        let link = GlassButton(title: "Link…", style: .text(theme.text(.blue)), theme: theme, height: 22, fontSize: 11.5,
                               accessibilityLabel: "Link terminal to the selected Claude profile") { [weak self, weak anchor] in
            self?.showClaudeTerminalProfile(from: anchor)
        }
        let row = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: width, height: 22))
        row.place(link, x: width - link.frame.width, y: 0)
        let text = makeLabel("Terminal claude uses ~/.claude", size: 11, color: theme.secondaryText)
        row.place(text, x: 0, y: 3, width: width - link.frame.width - 8)
        return row
    }

    private func showClaudeUsageImport(from anchor: NSView?) {
        guard !demoMode, let executable = Bundle.main.executableURL?.path else { return }
        let active = activeClaudeQuotaAccount
        let defaultFolders = Dictionary(uniqueKeysWithValues: ClaudeUsageImport.Account.allCases.map { account in
            (account, claudeDirectory(for: account).path)
        })
        let options = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 292, height: 26))
        options.addItems(withTitles: ["Personal", "Team"])
        if let active { options.selectItem(withTitle: active.rawValue.capitalized) }
        options.setAccessibilityLabel("Claude account")
        let config = NSTextField(frame: NSRect(x: 0, y: 0, width: 292, height: 26))
        config.placeholderString = "Claude config folder (optional)"
        config.setAccessibilityLabel("Claude config folder")
        let defaults = ClaudeUsageImport.Account.allCases.compactMap { account in
            defaultFolders[account].map { "\(account.rawValue.capitalized): \(($0 as NSString).abbreviatingWithTildeInPath)" }
        }.joined(separator: "\n")
        let guide = settingsPopoverMessage("Run the copied command in Terminal.\n\(defaults)", width: 292)
        showSettingsPopover(from: anchor, title: "Import Claude quota", rows: [options, config, guide], primary: "Copy command") {
            guard let account = ClaudeUsageImport.Account.allCases.first(where: {
                $0.rawValue == options.titleOfSelectedItem?.lowercased()
            }), let defaultFolder = defaultFolders[account] else { return "Select a Claude account." }
            let input = config.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                let command = try ClaudeCLI.usageExportCommand(for: account, directory: input.isEmpty ? defaultFolder : input, importer: executable)
                NSPasteboard.general.clearContents()
                return NSPasteboard.general.setString(command, forType: .string) ? nil : "Could not copy the Terminal command."
            } catch {
                return error.localizedDescription
            }
        }
    }

    func showClaudeUsageSetup(from anchor: NSView?, connect: Bool) {
        guard !demoMode, let executable = Bundle.main.executableURL?.path,
              !connect || claudeAvailableForUsage else { return }
        let title = connect ? "Connect Claude usage" : "Disconnect Claude usage"
        let settings = ClaudeStatusline.settingsURL(in: currentClaudeDirectory)
        let message = settingsPopoverMessage(connect
            ? "Add a local quota reader to your user-level Claude Code status line. Your existing command stays in place. Terminal sessions with another CLAUDE_CONFIG_DIR use separate settings."
            : "Restore your Claude Code status line and stop reading its quota in the app.",
            width: 292
        )
        showSettingsPopover(from: anchor, title: title, rows: [message], primary: connect ? "Connect" : "Disconnect") { [weak self] in
            guard let self else { return nil }
            do {
                if connect {
                    try ClaudeStatusline.connect(executable: executable, settings: settings)
                } else {
                    try ClaudeStatusline.disconnect(executable: executable, settings: settings)
                    self.claudeUsage = nil
                }
                self.claudeUsageConnected = connect
                self.claudeUsageConfigurationRevision += 1
                self.refreshUI()
                self.refreshClaudeUsage()
                return nil
            } catch {
                return error.localizedDescription
            }
        }
    }

    func upgradeClaudeTerminalProfileIfNeeded() {
        guard !demoMode, preferences.claudeTerminalProfileEnabled else { return }
        do {
            try ClaudeTerminalProfile.upgradeLegacyLink()
        } catch {
            NSLog("AI Account Switcher could not upgrade the Claude terminal profile link: \(error.localizedDescription)")
        }
    }

    func showClaudeTerminalProfile(from anchor: NSView?) {
        guard !demoMode else { return }
        let linked = preferences.claudeTerminalProfileEnabled
        let startup = ClaudeTerminalProfile.startupFile
        let path = (startup.path as NSString).abbreviatingWithTildeInPath
        let message = linked
            ? "Remove the Claude profile link from \(path)."
            : "Link \(path) so each new claude command in zsh follows the profile selected here. Reopen existing shells once to load the link. Running sessions keep their profile. Apps that start Claude Code themselves, such as T3 Code or an IDE, need one provider entry per profile folder."
        let detail = settingsPopoverMessage(message, width: 292)
        showSettingsPopover(from: anchor, title: "Terminal profile", rows: [detail], primary: linked ? "Unlink" : "Link") { [weak self] in
            guard let self else { return nil }
            do {
                try ClaudeTerminalProfile.setLinked(!linked, in: startup)
                if !linked, self.activeClaudeQuotaAccount != nil {
                    self.preferences.selectedClaudeDirectory = self.currentClaudeDirectory
                }
                self.preferences.claudeTerminalProfileEnabled = !linked
                return nil
            } catch {
                return error.localizedDescription
            }
        }
    }

    func signInToClaude(email: String?) {
        closeAccountPanel()
        claude.signIn(email: email) { [weak self] failure in
            if let failure {
                self?.showAlert(title: "Claude sign-in", message: failure)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                self?.claude.refresh()
            }
        }
    }

    func openClaudeUsage() {
        NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!)
    }
}
