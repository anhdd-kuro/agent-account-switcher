import AppKit
import Foundation

extension AccountSwitcherPanelView {

    func buildAccountsBody(into body: NSView, theme: PanelTheme) -> CGFloat {
        var y = sectionHeader("Codex", logo: "logo-openai", addLabel: "Add Codex account", add: { [weak self] in self?.actions.performSettingsAction(.addAccount) }, into: body, y: 0, theme: theme)
        y = buildCodexCards(into: body, y: y, theme: theme)
        y = sectionHeader("Claude", logo: "logo-claude", addLabel: "Sign in using Claude Code", add: { [weak self] in self?.actions.claude.signIn(nil) }, into: body, y: y + 6, theme: theme)
        y = buildClaudeCards(into: body, y: y, theme: theme)
        if state.openCode.isInstalled {
            y = sectionHeader("OpenCode", logo: "logo-opencode", addLabel: nil, add: {}, into: body, y: y + 6, theme: theme)
            y = buildOpenCodeCard(into: body, y: y, theme: theme)
        }
        if state.antigravity.isInstalled {
            y = sectionHeader("Antigravity", logo: "logo-antigravity", addLabel: nil, add: {}, into: body, y: y + 6, theme: theme)
            y = buildAntigravityCards(into: body, y: y, theme: theme)
        }
        guard state.cursor.isInstalled else { return y }
        y = sectionHeader("Grok Build", logo: "logo-cursor", addLabel: nil, add: {}, into: body, y: y + 6, theme: theme)
        return buildCursorCard(into: body, y: y, theme: theme)
    }

    private func sectionHeader(_ title: String, logo: String, addLabel: String?, add: @escaping () -> Void, into body: NSView, y: CGFloat, theme: PanelTheme) -> CGFloat {
        let height: CGFloat = 24
        if let image = MenuBarGlyph.logo(logo, size: 13, color: logo == "logo-claude" ? MenuBarGlyph.claudeOrange : (theme.isDark ? .white : theme.primaryText)) {
            let view = NSImageView(frame: NSRect(x: inset + 4, y: y + (height - 13) / 2, width: 13, height: 13))
            view.image = image
            body.addSubview(view)
        }
        let label = makeLabel(title, size: 11.5, weight: .semibold, color: theme.secondaryText)
        body.place(label, x: inset + 23, y: y + (height - label.frame.height) / 2, width: 120)
        if let addLabel {
            let button = GlassButton(symbol: "plus", style: .icon, theme: theme, height: 24, fontSize: 10, accessibilityLabel: addLabel, onPress: add)
            button.toolTip = addLabel
            body.place(button, x: Self.panelWidth - inset - button.frame.width, y: y + (height - button.frame.height) / 2)
        }
        return y + height + 6
    }

    private func buildCodexCards(into body: NSView, y startY: CGFloat, theme: PanelTheme) -> CGFloat {
        var y = startY
        guard !state.accounts.isEmpty else {
            let tile = emptyAccountsTile(theme: theme, y: y)
            body.addSubview(tile)
            return tile.frame.maxY + 8
        }
        let active = state.activeAccount ?? state.accounts.first(where: { $0.isActive })
        let others = orderedAccounts().filter { $0.email != active?.email }
        for (index, account) in ((active.map { [$0] } ?? []) + others).enumerated() {
            let card = codexCard(account, divider: index > 0, theme: theme, y: y)
            body.addSubview(card)
            y = card.frame.maxY
        }
        return y + 8
    }

    private func codexCard(_ listedAccount: CodexAccount, divider: Bool, theme: PanelTheme, y: CGFloat) -> NSView {
        let snapshot = state.codexUsageByEmail[listedAccount.email]
        let account = snapshot.map { listedAccount.applying($0) } ?? listedAccount
        let needsLogin = listedAccount.needsLogin || state.resetCreditsByEmail[account.email]?.needsLogin == true
        let isArmed = state.confirmBeforeSwitching && state.armedSwitchEmail == account.email && !state.isSwitching && !state.isRedeemingReset
        var trailing: [GlassButton] = []
        if needsLogin {
            trailing = [GlassButton(title: "Sign In…", style: .secondary, theme: theme, height: 24, fontSize: 12) { [weak self] in
                self?.actions.performSettingsAction(.addAccount)
            }]
        } else if isArmed {
            trailing = switchConfirmationButtons(theme: theme) { [weak self] in self?.actions.switchAccount(account.email) }
        }
        var windows: [(String, Int?, String)] = []
        if account.hasFiveHourLimit, let remaining = account.fiveHourRemaining {
            windows.append(("5h", remaining, MenuBarGlyph.relativeReset(snapshot?.fiveHour.resetAt) ?? CodexUsageText.fiveHourReset(from: account.fiveHourUsage)))
        }
        if let remaining = account.weeklyRemaining {
            windows.append(("7d", remaining, MenuBarGlyph.relativeReset(snapshot?.weekly.resetAt) ?? CodexUsageText.weeklyReset(from: account.weeklyUsage)))
        }
        let failed = state.failedSavedQuotaEmails.contains(account.email)
        let unavailable = account.isActive ? state.codexUsageError : (failed ? "Refresh failed" : "Refresh to check quota")
        let alias = state.codexAliases[account.email].flatMap { $0.isEmpty ? nil : $0 }
        let identity = [account.planLabel, alias == nil ? nil : account.email].compactMap { $0 }.joined(separator: " · ")
        let detail = account.isActive || snapshot == nil ? identity : (failed ? "Refresh failed · \(identity)" : "\(identity) · Last read")
        return usageCard(
            UsageCard(
                title: alias ?? account.email,
                detail: detail,
                isActive: account.isActive,
                needsLogin: needsLogin,
                windows: windows,
                usageNote: windows.isEmpty ? unavailable : nil,
                tooltip: account.isActive ? nil : (account.configFolder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Switch to \(account.email)"),
                switchAction: account.isActive || account.configFolder != nil || needsLogin || isArmed || state.isSwitching || state.isRedeemingReset ? nil : { [weak self] in self?.actions.switchAccount(account.email) },
                actionLabel: "Switch to \(account.email)"
            ),
            trailing: trailing + accountControls(
                name: "Codex \(account.email)", isShown: state.menuBarCodexEmails.contains(account.email), modeEnabled: state.usageMode != .off, theme: theme,
                editAlias: { [weak self] in self?.actions.editAccountLabel(account.email, $0) },
                setShown: { [weak self] in self?.actions.setCodexInMenuBar(account.email, $0) }
            ),
            divider: divider,
            theme: theme,
            y: y
        )
    }

    private func accountControls(name: String, isShown: Bool, modeEnabled: Bool, theme: PanelTheme,
                                 editAlias: ((NSView) -> Void)?, setShown: ((Bool) -> Void)?) -> [NSButton] {
        var controls: [NSButton] = []
        if let editAlias {
            let edit = GlassButton(symbol: "pencil", style: .icon, theme: theme, height: 20, fontSize: 10,
                                   accessibilityLabel: "Edit alias for \(name)", onPressFrom: { editAlias($0) })
            edit.toolTip = "Edit alias"
            controls.append(edit)
        }
        if let setShown {
            let toggle = ToggleSwitch(isOn: modeEnabled && isShown, theme: theme, accessibilityLabel: "Show \(name) in menu bar") { setShown(!isShown) }
            toggle.isEnabled = modeEnabled
            toggle.alphaValue = modeEnabled ? 1 : 0.5
            toggle.toolTip = "Show in menu bar"
            controls.append(toggle)
        }
        return controls
    }

    func switchConfirmationButtons(theme: PanelTheme, confirm: @escaping () -> Void) -> [GlassButton] {
        [
            GlassButton(title: "Cancel", style: .secondary, theme: theme, height: 24) { [weak self] in
                self?.actions.performSettingsAction(.cancelSwitchConfirmation)
            },
            GlassButton(title: "Confirm", style: .primary, theme: theme, height: 24, onPress: confirm)
        ]
    }

    private struct UsageCard {
        let title: String
        let detail: String
        let isActive: Bool
        let needsLogin: Bool
        let windows: [(String, Int?, String)]
        let usageNote: String?
        let tooltip: String?
        let switchAction: (() -> Void)?
        var actionLabel: String? = nil
        var windowAccessibilityTitles: [String]? = nil
    }
    private func usageCard(_ card: UsageCard, trailing: [NSButton], divider: Bool, theme: PanelTheme, y: CGFloat) -> NSView {
        let headerHeight: CGFloat = 22
        let rowHeight: CGFloat = 18
        let padding: CGFloat = 9
        let bodyRows = card.needsLogin || card.usageNote != nil ? 1 : card.windows.count
        let height = padding + headerHeight + 4 + CGFloat(bodyRows) * rowHeight + padding
        let row = TileView(
            frame: NSRect(x: inset, y: y, width: contentWidth, height: height),
            fill: .clear,
            border: .clear,
            borderWidth: 0,
            cornerRadius: 8,
            hoverFill: card.switchAction == nil ? nil : theme.tileHoverFill,
            accessibilityLabel: card.switchAction == nil ? nil : (card.actionLabel ?? "Switch to \(card.title)"),
            action: card.switchAction
        )
        row.toolTip = card.tooltip
        // Dim the account, not its buttons: a dimmed switch reads as disabled.
        defer {
            if !card.isActive {
                for view in row.subviews where !(view is NSButton) { view.alphaValue = 0.5 }
            }
        }
        if divider {
            row.addSubview(HairlineView(frame: NSRect(x: 6, y: 0, width: contentWidth - 12, height: 0.5), color: theme.hairline))
        }

        var rightEdge = contentWidth - 6
        for button in trailing.reversed() {
            rightEdge -= button.frame.width
            row.place(button, x: rightEdge, y: padding + (headerHeight - button.frame.height) / 2)
            rightEdge -= 6
        }
        if card.needsLogin {
            let tag = CapsuleTagView(text: "Signed out", theme: theme, foreground: theme.text(.red), background: theme.tint(.red))
            rightEdge -= tag.frame.width
            row.place(tag, x: rightEdge, y: padding + (headerHeight - tag.frame.height) / 2)
            rightEdge -= 8
        }

        let textX: CGFloat = card.isActive ? 18 : 6
        if card.isActive {
            let dot = NSView(frame: NSRect(x: 6, y: padding + (headerHeight - 6) / 2, width: 6, height: 6))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            dot.layer?.backgroundColor = theme.accent.cgColor
            row.addSubview(dot)
        }
        let available = rightEdge - textX
        let title = makeLabel(card.title, size: 13, weight: .semibold, color: theme.primaryText)
        let detail = makeLabel(card.detail, size: 11, color: theme.secondaryText)
        let titleWidth = min(title.frame.width, available - min(detail.frame.width, 56) - 8)
        title.toolTip = card.title
        row.place(title, x: textX, y: padding + (headerHeight - title.frame.height) / 2, width: titleWidth)
        detail.toolTip = card.detail
        let detailX = textX + titleWidth + 8
        if available - (detailX - textX) > 24 {
            row.place(detail, x: detailX, y: padding + (headerHeight - detail.frame.height) / 2 + 1, width: available - (detailX - textX))
        }

        var rowY = padding + headerHeight + 4
        if card.needsLogin {
            row.place(makeLabel("Session expired · usage unavailable", size: 11, color: theme.secondaryText), x: 6, y: rowY + 2, width: contentWidth - 12)
            return row
        }
        if let usageNote = card.usageNote {
            let label = makeLabel(usageNote, size: 11, color: theme.secondaryText)
            label.toolTip = usageNote
            row.place(label, x: 6, y: rowY + 2, width: contentWidth - 12)
        }
        for (index, (label, percent, reset)) in card.windows.enumerated() {
            let spoken = card.windowAccessibilityTitles.flatMap { index < $0.count ? $0[index] : nil }
            row.addSubview(UsageBarRowView(
                frame: NSRect(x: 6, y: rowY, width: contentWidth - 12, height: rowHeight),
                label: label,
                percent: percent,
                reset: reset,
                color: theme.color(PanelTheme.usageTone(for: percent)),
                theme: theme,
                accessibilityTitle: spoken
            ))
            rowY += rowHeight
        }
        return row
    }

    private func emptyAccountsTile(theme: PanelTheme, y: CGFloat) -> NSView {
        let tile = TileView(frame: NSRect(x: inset, y: y, width: contentWidth, height: 150), fill: theme.tileFill, border: theme.tileBorder)
        tile.addSubview(MonogramView(frame: NSRect(x: 12, y: 14, width: 32, height: 32), text: "", fill: theme.tint(.blue), textColor: theme.text(.blue), symbol: "person.crop.circle.badge.plus"))
        tile.place(makeLabel("No saved accounts", size: 13, weight: .semibold, color: theme.primaryText), x: 52, y: 15, width: contentWidth - 64)
        tile.place(makeLabel("Sign in once for each ChatGPT account.", size: 11, color: theme.secondaryText), x: 52, y: 33, width: contentWidth - 64)
        if let lastError = state.lastError, !lastError.isEmpty {
            let error = makeLabel(lastError, size: 11, color: theme.text(.orange))
            error.toolTip = lastError
            tile.place(error, x: 12, y: 64, width: contentWidth - 24)
        }
        let add = GlassButton(title: "Add Account…", style: .primary, theme: theme) { [weak self] in
            self?.actions.performSettingsAction(.addAccount)
        }
        tile.place(add, x: 12, y: 108)
        let device = GlassButton(title: "Device Login…", style: .secondary, theme: theme) { [weak self] in
            self?.actions.performSettingsAction(.addDeviceAccount)
        }
        tile.place(device, x: 12 + add.frame.width + 8, y: 108)
        return tile
    }

    func orderedAccounts() -> [CodexAccount] {
        state.accounts.sorted { left, right in
            let leftPriority = CodexAccountOrdering.priority(label: state.label(for: left))
            let rightPriority = CodexAccountOrdering.priority(label: state.label(for: right))
            if leftPriority != rightPriority { return leftPriority < rightPriority }
            return state.label(for: left).localizedCaseInsensitiveCompare(state.label(for: right)) == .orderedAscending
        }
    }


}


extension AccountSwitcherPanelView {
    fileprivate func buildCursorCard(into body: NSView, y: CGFloat, theme: PanelTheme) -> CGFloat {
        let label = state.cursorDisplayLabel ?? "Grok Build"
        let row = providerUsageRow(title: label, buttonLabel: "Usage Dashboard", action: .openCursorUsage, theme: theme, y: y)
        body.addSubview(row)
        return row.frame.maxY + 8
    }

    private func buildClaudeCards(into body: NSView, y: CGFloat, theme: PanelTheme) -> CGFloat {
        var nextY = y
        let active = state.claude.activeUsageAccount
        if let account = state.claude.active {
            let row = claudeCard(account: account, slot: active, isActive: true, divider: false, y: nextY, theme: theme)
            body.addSubview(row)
            nextY = row.frame.maxY
        }
        for slot in ClaudeUsageImport.Account.allCases where slot != active {
            let account = state.claude.profiles[slot]
            guard state.claude.active != nil || account != nil || state.claude.usageByAccount[slot] != nil else { continue }
            let row = claudeCard(account: account, slot: slot, isActive: false, divider: nextY > y, y: nextY, theme: theme)
            body.addSubview(row)
            nextY = row.frame.maxY
        }
        for folder in state.claude.folders {
            let row = claudeFolderCard(folder, divider: nextY > y, y: nextY, theme: theme)
            body.addSubview(row)
            nextY = row.frame.maxY
        }
        if nextY == y {
            let row = providerUsageRow(title: "No Claude accounts", detail: state.claude.lastError, buttonLabel: "Sign In to Claude…",
                                       action: .addClaudeAccount, theme: theme, y: y)
            body.addSubview(row)
            nextY = row.frame.maxY
        }
        return nextY + 8
    }

    private func claudeWindows(_ reading: ClaudeUsageReading?) -> [(String, Int?, String)] {
        [("5h", reading?.fiveHour), ("7d", reading?.weekly)].compactMap { label, quota in
            quota.map { (label, $0.remainingPercent, MenuBarGlyph.relativeReset($0.resetAt) ?? "") }
        }
    }

    private func claudeFolderCard(_ folder: ClaudeFolderAccount, divider: Bool, y: CGFloat, theme: PanelTheme) -> NSView {
        let account = folder.account
        let windows = claudeWindows(folder.usage)
        let detail = [account.planLabel, account.email].filter { !$0.isEmpty }.joined(separator: " · ")
        return usageCard(
            UsageCard(title: state.label(for: account), detail: detail, isActive: false, needsLogin: false, windows: windows,
                      usageNote: windows.isEmpty ? "Quota unavailable" : nil, tooltip: nil, switchAction: nil),
            trailing: accountControls(
                name: "Claude \(account.email)", isShown: state.claude.menuBarFolderIDs.contains(account.id),
                modeEnabled: state.claudeUsageMode != .off, theme: theme,
                editAlias: { [weak self] in self?.actions.claude.editAccountLabel(account.id, $0) },
                setShown: { [weak self] in self?.actions.claude.setFolderInMenuBar(account.id, $0) }
            ),
            divider: divider, theme: theme, y: y
        )
    }

    private func buildOpenCodeCard(into body: NSView, y: CGFloat, theme: PanelTheme) -> CGFloat {
        let usage = state.openCode.usage
        let windows: [(String, Int?, String)] = [("5h", usage?.rolling), ("7d", usage?.weekly), ("30d", usage?.monthly)].compactMap { label, window in
            window.map { (label, $0.remainingPercent, MenuBarGlyph.relativeReset($0.resetAt) ?? "") }
        }
        let error = state.openCode.error
        let row = usageCard(
            UsageCard(title: "OpenCode Go", detail: windows.isEmpty ? "" : (error ?? ""), isActive: true, needsLogin: false, windows: windows,
                      usageNote: windows.isEmpty ? (error ?? (usage == nil ? "Checking usage…" : "No OpenCode Go limits")) : nil,
                      tooltip: nil, switchAction: nil),
            trailing: accountControls(name: "OpenCode", isShown: state.showsOpenCodeInMenuBar, modeEnabled: true, theme: theme,
                                      editAlias: nil, setShown: { [weak self] in self?.actions.setOpenCodeInMenuBar($0) }),
            divider: false, theme: theme, y: y
        )
        body.addSubview(row)
        return row.frame.maxY + 8
    }

    private func buildAntigravityCards(into body: NSView, y startY: CGFloat, theme: PanelTheme) -> CGFloat {
        var y = startY
        let hasAccounts = !state.antigravity.accounts.isEmpty
        let accounts = hasAccounts
            ? state.antigravity.accounts
            : [AntigravityAccount(id: AntigravityAccount.defaultID, title: "Antigravity", folderPath: nil, usage: nil, error: state.antigravity.error)]
        for (index, account) in accounts.enumerated() {
            let title = state.antigravityDisplayLabels[account.id] ?? account.title
            let groups = account.usage?.groups ?? []
            let multiGroup = groups.count > 1
            var windows: [(String, Int?, String)] = []
            var accessibilityTitles: [String] = []
            for group in groups {
                let prefix = multiGroup ? group.barPrefix : ""
                for (short, spoken, window) in [("\(prefix)5h", "\(group.title) 5h", group.fiveHour), ("\(prefix)7d", "\(group.title) 7d", group.weekly)] {
                    guard let window else { continue }
                    windows.append((short, window.remainingPercent, MenuBarGlyph.relativeReset(window.resetAt) ?? ""))
                    accessibilityTitles.append(spoken)
                }
            }
            let detailParts = [account.folderPath, windows.isEmpty ? nil : account.error].compactMap { $0 }.filter { !$0.isEmpty }
            let tooltip = groups.isEmpty ? account.folderPath : groups.map(\.title).joined(separator: " · ")
            let note = windows.isEmpty ? (account.error ?? (account.usage == nil ? "Checking usage…" : "No Antigravity limits")) : nil
            let controlName = (account.isDefault && state.antigravityDisplayLabels[account.id] == nil) ? "Antigravity" : "Antigravity \(title)"
            let row = usageCard(
                UsageCard(title: title, detail: detailParts.joined(separator: " · "), isActive: account.isDefault, needsLogin: false,
                          windows: windows, usageNote: note, tooltip: tooltip, switchAction: nil,
                          windowAccessibilityTitles: multiGroup ? accessibilityTitles : nil),
                trailing: accountControls(name: controlName,
                                          isShown: state.menuBarAntigravityIDs.contains(account.id),
                                          modeEnabled: true, theme: theme,
                                          editAlias: hasAccounts ? { [weak self] in self?.actions.editAntigravityLabel(account.id, $0) } : nil,
                                          setShown: { [weak self] in self?.actions.setAntigravityInMenuBar(account.id, $0) }),
                divider: index > 0, theme: theme, y: y
            )
            body.addSubview(row)
            y = row.frame.maxY
        }
        return y + 8
    }

    private func claudeCard(account: ClaudeAccountSummary?, slot: ClaudeUsageImport.Account?, isActive: Bool,
                            divider: Bool, y: CGFloat, theme: PanelTheme) -> NSView {
        let name = slot?.rawValue.capitalized ?? "Claude Code"
        let title = account.map { state.label(for: $0) } ?? name
        let pending = slot != nil && state.claude.pendingProfile == slot
        let signingIn = pending && state.claude.isSigningIn
        let action: (() -> Void)? = slot.flatMap { account in
            guard state.claude.usageAvailable, signingIn || !isActive && state.claude.pendingProfile == nil else { return nil }
            return { [weak self] in self?.actions.claude.switchProfile(account) }
        }
        let reading = slot.flatMap { state.claude.usageByAccount[$0] }
        let windows = claudeWindows(reading)
        let profileDetail = [account?.planLabel, account?.email].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let detail = pending ? (state.claude.profileProgressText ?? profileDetail) : profileDetail
        let tooltip = action.map { _ in signingIn ? "Cancel the pending profile change" : "Select Claude \(name)" }
        var trailing: [GlassButton] = []
        if isActive && reading == nil && state.claude.usageAvailable && !state.claude.usageConnected {
            trailing.append(GlassButton(title: "Connect Usage…", style: .secondary, theme: theme, height: 24, onPressFrom: { [weak self] button in
                self?.actions.performSettingsAction(.connectClaudeUsage, from: button)
            }))
        }
        return usageCard(
            UsageCard(title: title, detail: detail, isActive: isActive, needsLogin: false, windows: windows,
                      usageNote: nil, tooltip: tooltip, switchAction: action,
                      actionLabel: signingIn ? "Cancel Claude sign-in" : "Switch to Claude \(name)"),
            trailing: trailing + accountControls(
                name: "Claude \(name)", isShown: slot.map(state.menuBarClaudeAccounts.contains) ?? false,
                modeEnabled: state.claudeUsageMode != .off, theme: theme,
                editAlias: account.map { account in { [weak self] in self?.actions.claude.editAccountLabel(account.id, $0) } },
                setShown: slot.map { slot in { [weak self] in self?.actions.claude.setInMenuBar(slot, $0) } }
            ),
            divider: divider, theme: theme, y: y
        )
    }

    func providerUsageRow(title: String, detail: String? = nil, buttonLabel: String,
                          action: SettingsPanelAction, theme: PanelTheme, y: CGFloat) -> NSView {
        let row = TileView(frame: NSRect(x: inset, y: y, width: contentWidth, height: detail == nil ? 42 : 54),
                           fill: theme.tileFill, border: theme.tileBorder)
        let button = GlassButton(title: buttonLabel, style: .secondary, theme: theme, height: 24, onPressFrom: { [weak self] button in
            self?.actions.performSettingsAction(action, from: button)
        })
        let x = contentWidth - button.frame.width - 12
        row.place(button, x: x, y: (row.frame.height - button.frame.height) / 2)
        row.place(makeLabel(title, size: 12.5, weight: .semibold, color: theme.primaryText), x: 12, y: detail == nil ? 13 : 10, width: x - 22)
        if let detail {
            let label = makeLabel(detail, size: 11, color: theme.secondaryText)
            label.toolTip = detail
            row.place(label, x: 12, y: 30, width: x - 22)
        }
        return row
    }
}
