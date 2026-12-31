import AppKit
import Foundation

extension AppDelegate {
    func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.toolTip = "AI Account Switcher"
        button.image = MenuBarGlyph.symbol("arrow.left.arrow.right", color: nil)
        button.imagePosition = .imageOnly
        button.imageHugsTitle = true
        button.target = self
        button.action = #selector(toggleAccountPanel)
    }

    func updateStatusTitle() {
        let titleKey = statusTitleKey()
        guard titleKey != currentStatusTitleKey else { return }
        currentStatusTitleKey = titleKey
        guard let button = statusItem.button else { return }
        let content = statusItemContent()
        button.title = ""
        button.image = content.image
        button.imagePosition = content.image == nil ? .noImage : (content.title.length == 0 ? .imageOnly : .imageLeading)
        button.attributedTitle = content.title
        button.setAccessibilityLabel(content.accessibilityLabel)
        statusItem.length = NSStatusItem.variableLength
        button.needsDisplay = true
    }

    func statusItemContent() -> (image: NSImage?, title: NSAttributedString, accessibilityLabel: String) {
        let compact = preferences.toolbarDisplayStyle == .compact
        let fontSize: CGFloat = compact ? 11 : 12.5
        let parts = menuBarUsageParts()
        guard !parts.isEmpty else {
            return (MenuBarGlyph.symbol("arrow.left.arrow.right", color: nil), NSAttributedString(string: ""), "AI Account Switcher")
        }
        let title = MenuBarGlyph.usageTitle(parts.map(\.part), fontSize: fontSize, compact: compact, lowColor: PanelTheme.current(for: nil).color(.red))
        return (nil, title, parts.map(\.spoken).joined(separator: ". "))
    }

    func menuBarUsageParts(showProgress: Bool = true) -> [(part: MenuBarGlyph.UsagePart, spoken: String)] {
        var parts: [(part: MenuBarGlyph.UsagePart, spoken: String)] = []
        if preferences.usageMode != .off {
            var codexParts = codexMenuBarParts()
            if showProgress, let operation = statusAnimationTitle {
                var part = operation == "Switching" ? codexParts.first?.part : nil
                if part == nil { part = .init(logo: "logo-openai", text: "\(operation)…", isLow: false) }
                part?.spinnerFrame = switchAnimationFrame
                if let part {
                    let others = operation == "Switching" ? Array(codexParts.dropFirst()) : []
                    codexParts = [(part, "Codex \(operation.lowercased())…")] + others
                }
            } else if showProgress, let resetStatusText {
                codexParts = [(.init(logo: "logo-openai", text: resetStatusText, isLow: false), "Codex \(resetStatusText)")]
            }
            parts += codexParts
        }
        if preferences.claudeUsageMode != .off {
            let visibleAccounts = ClaudeUsageImport.Account.allCases.filter(showsClaudeInMenuBar)
            let visibleFolders = claudeFolderAccounts.filter { preferences.showsClaudeFolderInMenuBar($0.account.id) }
            let showsLabels = visibleAccounts.count + visibleFolders.count > 1
            let switchingAccount = showProgress ? pendingClaudeProfile?.account : nil
            let loadingAccount = switchingAccount.flatMap { target in
                visibleAccounts.first(where: { $0 == target }) ?? visibleAccounts.first(where: { $0 == activeClaudeQuotaAccount }) ?? visibleAccounts.first
            }
            for account in visibleAccounts {
                let quota = claudeQuota(for: account)
                let name = "Claude \(account.rawValue.capitalized)"
                var part = menuBarQuotaPart(provider: name, logo: "logo-claude", mode: preferences.claudeUsageMode,
                                            fiveHour: (quota?.fiveHour?.remainingPercent, quota?.fiveHour?.resetAt),
                                            weekly: (quota?.weekly?.remainingPercent, quota?.weekly?.resetAt))
                    ?? (.init(logo: "logo-claude", text: "", isLow: false), "\(name) quota unavailable")
                if showsLabels { part.part.account = claudeMenuBarLabel(for: account) }
                if account == loadingAccount, let switchingAccount {
                    part.part.spinnerFrame = switchAnimationFrame
                    let action = if let request = pendingClaudeProfile, request.loginDeadline != nil { "signing in to" }
                        else if pendingClaudeProfile?.openInTerminal == true { "opening" }
                        else { "switching to" }
                    part.spoken = "Claude \(action) \(switchingAccount.rawValue.capitalized)…"
                }
                parts.append(part)
            }
            for folder in visibleFolders {
                let quota = folder.currentUsage()
                let label = preferences.claudeDisplayLabels[folder.account.id].map(preferences.shortLabel)
                    ?? preferences.defaultLabel(forEmail: folder.account.email)
                let name = "Claude \(label)"
                var part = menuBarQuotaPart(provider: name, logo: "logo-claude", mode: preferences.claudeUsageMode,
                                            fiveHour: (quota?.fiveHour?.remainingPercent, quota?.fiveHour?.resetAt),
                                            weekly: (quota?.weekly?.remainingPercent, quota?.weekly?.resetAt))
                    ?? (.init(logo: "logo-claude", text: "", isLow: false), "\(name) quota unavailable")
                if showsLabels { part.part.account = label }
                parts.append(part)
            }
        }
        if preferences.showsOpenCodeInMenuBar, let usage = openCode.state.usage?.current(),
           let part = menuBarQuotaPart(provider: "OpenCode", logo: "logo-opencode", mode: .both,
                                       fiveHour: (usage.rolling?.remainingPercent, usage.rolling?.resetAt),
                                       weekly: (usage.weekly?.remainingPercent, usage.weekly?.resetAt)) {
            parts.append(part)
        }
        let visibleAntigravity = antigravity.state.current().accounts.compactMap { account -> (AntigravityAccount, AntigravityQuotaGroup)? in
            guard preferences.showsAntigravityInMenuBar(id: account.id), let group = account.usage?.primaryGroup else { return nil }
            return (account, group)
        }
        let showsAntigravityLabels = visibleAntigravity.count > 1
        for (account, group) in visibleAntigravity {
            let label = preferences.antigravityDisplayLabels[account.id].map(preferences.shortLabel) ?? account.menuBarBadge
            let name = showsAntigravityLabels ? "Antigravity \(label)" : "Antigravity"
            if var part = menuBarQuotaPart(provider: name, logo: "logo-antigravity", mode: .both,
                                           fiveHour: (group.fiveHour?.remainingPercent, group.fiveHour?.resetAt),
                                           weekly: (group.weekly?.remainingPercent, group.weekly?.resetAt)) {
                if showsAntigravityLabels { part.part.account = label }
                parts.append(part)
            }
        }
        return parts
    }

    private func codexMenuBarParts() -> [(part: MenuBarGlyph.UsagePart, spoken: String)] {
        let saved = codexUsageCache.snapshots(for: demoMode ? [] : accounts)
        let visible = menuBarCodexAccounts()
        let showsLabels = visible.count > 1
        return visible.compactMap { account in
            let snapshot = directUsageSnapshotsByEmail[account.email] ?? saved[account.email]
            let current = snapshot.map(account.applying) ?? account
            let name = showsLabels ? "Codex \(toolbarLabel(for: account))" : "Codex"
            var part: (part: MenuBarGlyph.UsagePart, spoken: String)?
            if current.needsLogin {
                part = (.init(logo: "logo-openai", text: "Sign in", isLow: true), "\(name) needs a fresh sign-in")
            } else {
                part = menuBarQuotaPart(provider: name, logo: "logo-openai",
                                        mode: current.hasFiveHourLimit ? preferences.usageMode : .weekly,
                                        fiveHour: (current.fiveHourRemaining, snapshot?.fiveHour.resetAt),
                                        weekly: (current.weeklyRemaining, snapshot?.weekly.resetAt))
                if part == nil, showsLabels {
                    part = (.init(logo: "logo-openai", text: remainingPercentText(nil), isLow: false), "\(name) quota unavailable")
                }
            }
            if showsLabels { part?.part.account = toolbarLabel(for: account) }
            return part
        }
    }

    private func claudeMenuBarLabel(for account: ClaudeUsageImport.Account) -> String {
        let profile = account == activeClaudeQuotaAccount ? claude.active : preferences.savedClaudeProfile(for: account)
        return preferences.shortLabel(profile.flatMap { preferences.claudeDisplayLabels[$0.id] } ?? String(account.rawValue.prefix(1)))
    }

    func showsClaudeInMenuBar(_ account: ClaudeUsageImport.Account) -> Bool {
        let isKnown = account == activeClaudeQuotaAccount || claudeQuota(for: account) != nil
            || preferences.savedClaudeProfile(for: account) != nil
        return preferences.showsClaudeQuotaInMenuBar(account, isKnown: isKnown)
    }

    private func menuBarQuotaPart(provider: String, logo: String, mode: UsageDisplayMode,
                                  fiveHour: (percent: Int?, reset: Date?), weekly: (percent: Int?, reset: Date?))
        -> (part: MenuBarGlyph.UsagePart, spoken: String)? {
        let windows = [
            (label: "5h", spoken: "5-hour", quota: mode == .fiveHour || mode == .both ? fiveHour : (nil, nil)),
            (label: "7d", spoken: "weekly", quota: mode == .weekly || mode == .both ? weekly : (nil, nil))
        ].compactMap { window -> (label: String, spoken: String, percent: Int, reset: String?)? in
            guard let percent = window.quota.percent else { return nil }
            return (window.label, window.spoken, percent, MenuBarGlyph.relativeReset(window.quota.reset))
        }
        guard let first = windows.first else { return nil }
        let stacked = windows.count > 1
        let lines = stacked ? windows.map { [$0.label, remainingPercentText($0.percent), $0.reset ?? ""] } : nil
        let spoken = windows.map { "\($0.spoken) \(remainingPercentText($0.percent))" }.joined(separator: ", ")
        let part = MenuBarGlyph.UsagePart(logo: logo, text: remainingPercentText(first.percent),
                                         isLow: windows.contains { $0.percent < 10 },
                                         reset: stacked ? nil : first.reset, lines: lines)
        return (part, "\(provider) \(spoken) left")
    }

    func statusTitleKey() -> String {
        let parts = menuBarUsageParts().map { part, spoken in
            let lines = part.lines?.map { $0.joined(separator: ",") }.joined(separator: ";") ?? ""
            let spinner = part.spinnerFrame.map { String($0 % 12) } ?? "-"
            return "\(part.logo)|\(part.account ?? "")|\(part.text)|\(part.isLow)|\(part.reset ?? "")|\(lines)|\(spinner)|\(spoken)"
        }
        return parts.joined(separator: "||") + "|\(preferences.toolbarDisplayStyle.rawValue)"
    }

    func setResetStatus(_ text: String?) {
        resetStatusText = text
        currentStatusTitleKey = ""
        updateStatusTitle()
    }

    func toolbarAccounts() -> [CodexAccount] {
        accounts.sorted { left, right in
            let leftPriority = toolbarSortPriority(for: left)
            let rightPriority = toolbarSortPriority(for: right)
            if leftPriority != rightPriority {
                return leftPriority < rightPriority
            }
            return left.email.localizedCaseInsensitiveCompare(right.email) == .orderedAscending
        }
    }

    /// The active account comes first, so its position tells it apart.
    func menuBarCodexAccounts() -> [CodexAccount] {
        let visible = toolbarAccounts().filter { preferences.showsCodexQuotaInMenuBar($0.email) }
        return visible.filter(\.isActive) + visible.filter { !$0.isActive }
    }

    func toolbarSortPriority(for account: CodexAccount) -> Int {
        CodexAccountOrdering.priority(label: toolbarLabel(for: account))
    }

    func toolbarLabel(for account: CodexAccount) -> String {
        if let custom = preferences.customLabel(forEmail: account.email), !custom.isEmpty {
            return preferences.shortLabel(custom)
        }
        return preferences.defaultLabel(forEmail: account.email)
    }

    func remainingPercentText(_ remaining: Int?) -> String {
        guard let remaining else { return "--%" }
        return "\(max(0, min(100, remaining)))%"
    }

    @discardableResult
    func beginStatusAnimation(title: String) -> Int {
        statusAnimationGeneration += 1
        statusAnimationTitle = title
        resetStatusText = nil
        updateStatusAnimationTimer()
        return statusAnimationGeneration
    }

    func updateStatusAnimationTimer() {
        if statusAnimationTitle != nil || pendingClaudeProfile != nil {
            if switchAnimationTimer == nil {
                switchAnimationFrame = 0
                let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.switchAnimationFrame = (self.switchAnimationFrame + 1) % 12
                    self.updateStatusTitle()
                }
                timer.tolerance = 0.02
                RunLoop.main.add(timer, forMode: .common)
                switchAnimationTimer = timer
            }
        } else {
            switchAnimationTimer?.invalidate()
            switchAnimationTimer = nil
        }
        updateStatusTitle()
    }

    func endStatusAnimation(expectedGeneration: Int? = nil) {
        if let expectedGeneration, expectedGeneration != statusAnimationGeneration {
            return
        }
        statusAnimationTitle = nil
        resetStatusText = nil
        updateStatusAnimationTimer()
    }

    func watchedLimits() -> [WatchedLimit] {
        var limits: [WatchedLimit] = []
        for (email, snapshot) in directUsageSnapshotsByEmail {
            let name = accounts.first { $0.email == email }.map { preferences.displayLabel(for: $0) } ?? email
            if snapshot.fiveHourReported {
                limits.append(WatchedLimit(key: "codex|\(email)|5h", title: "Codex \(name) 5h", remaining: snapshot.fiveHour.remainingPercent))
            }
            if snapshot.weeklyReported {
                limits.append(WatchedLimit(key: "codex|\(email)|7d", title: "Codex \(name) 7d", remaining: snapshot.weekly.remainingPercent))
            }
        }
        return limits
    }

    func celebrateLimitResets() {
        let resets = limitResetWatcher.observe(watchedLimits())
        guard !resets.isEmpty else { return }
        Celebration.celebrate(resets, anchor: statusItem.button?.window?.frame)
    }
}
