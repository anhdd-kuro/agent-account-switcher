import AppKit
import Foundation

extension AccountSwitcherPanelView {

    private struct SettingsRow {
        let height: CGFloat
        let build: (NSView, CGFloat) -> Void
    }

    private static let healthColumns = (check: CGFloat(88), status: CGFloat(184), updated: CGFloat(284))

    func buildSettingsBody(into body: NSView, theme: PanelTheme) -> CGFloat {
        var y: CGFloat = 0

        let menuBarRows = [
            segmentedRow("Codex", options: [
                ("Off", state.usageMode == .off, .usageOff),
                ("5-hour", state.usageMode == .fiveHour, .usageFiveHour),
                ("Weekly", state.usageMode == .weekly, .usageWeekly),
                ("Both", state.usageMode == .both, .usageBoth)
            ], theme: theme),
            segmentedRow("Claude", options: [
                ("Off", state.claudeUsageMode == .off, .claudeUsageOff),
                ("5-hour", state.claudeUsageMode == .fiveHour, .claudeUsageFiveHour),
                ("Weekly", state.claudeUsageMode == .weekly, .claudeUsageWeekly),
                ("Both", state.claudeUsageMode == .both, .claudeUsageBoth)
            ], theme: theme),
            segmentedRow("Size", options: [
                ("Large", state.toolbarDisplayStyle == .detailed, .styleDetailed),
                ("Small", state.toolbarDisplayStyle == .compact, .styleCompact)
            ], theme: theme),
            menuBarPreviewRow(theme: theme)
        ]
        y = addSection("Menu bar", rows: menuBarRows, into: body, y: y, theme: theme)

        y = addSection("Automation", rows: [
            toggleRow("Follow ChatGPT", detail: "Show only while ChatGPT is open", isOn: state.launchAtLoginEnabled, action: .toggleLaunchAtLogin, theme: theme),
            toggleRow("Usage reminder", detail: "Alert when the active Codex account runs low", isOn: state.remindersEnabled, action: .toggleUsageReminder, popup: ("at \(state.reminderThreshold)%", .editUsageReminder), theme: theme),
            toggleRow("Reopen on same desktop", detail: "Relaunch Codex on the desktop it was on, not the current one", isOn: state.reopenOnSameDesktop, action: .toggleReopenOnSameDesktop, theme: theme),
            toggleRow("Toast on limit reset", detail: "Show a brief message when a limit resets", isOn: state.toastOnReset, action: .toggleToastOnReset, theme: theme),
            toggleRow("Fireworks on limit reset", detail: "Celebrate when a limit refills after you were near it", isOn: state.confettiOnReset, action: .toggleConfettiOnReset, theme: theme),
            popupRow("Test celebration", detail: "Play the toast and fireworks now", value: "Play", action: .testCelebration, theme: theme),
            toggleRow("Confirm before switching", detail: "Confirm manual Codex switches", isOn: state.confirmBeforeSwitching, action: .toggleConfirmSwitch, theme: theme)
        ], into: body, y: y, theme: theme)

        var accountRows = orderedAccounts().map { settingsAccountRow($0, theme: theme) }
        accountRows.append(navRow("Add Account…", value: "Browser sign-in", symbol: "plus", tint: .blue, action: .addAccount, theme: theme))
        accountRows.append(navRow("Device Login…", value: "Code on another device", symbol: "desktopcomputer", tint: .neutral, action: .addDeviceAccount, theme: theme))
        accountRows.append(navRow("Config folders", value: configFolderCount(.codex), action: .codexConfigFolders, theme: theme))
        y = addSection("Codex accounts", rows: accountRows, into: body, y: y, theme: theme)

        var claudeRows = state.claude.accounts.map { settingsClaudeRow($0, theme: theme) }
        claudeRows.append(navRow("Claude Sign-In…", value: "Claude Code", symbol: "person.crop.circle", tint: .blue, action: .addClaudeAccount, theme: theme))
        if state.claude.usageAvailable {
            let connected = state.claude.usageConnected
            claudeRows.append(popupRow("Local usage", detail: "Read quota from the Claude Code status line",
                                       value: connected ? "Disconnect…" : "Connect…",
                                       action: connected ? .disconnectClaudeUsage : .connectClaudeUsage, theme: theme))
            claudeRows.append(navRow("Terminal profile", value: state.claude.terminalProfileLinked ? "Linked" : "Link…",
                                     action: .claudeTerminalProfile, theme: theme))
        }
        claudeRows.append(navRow("Usage & Resets", value: "Claude", action: .claudeQuotaSettings, theme: theme))
        claudeRows.append(navRow("Config folders", value: configFolderCount(.claude), action: .claudeConfigFolders, theme: theme))
        y = addSection("Claude accounts", rows: claudeRows, into: body, y: y, theme: theme)
        if state.antigravity.isInstalled {
            y = addSection("Antigravity", rows: [
                navRow("Config folders", value: configFolderCount(.antigravity), action: .antigravityConfigFolders, theme: theme)
            ], into: body, y: y, theme: theme)
        }
        if state.cursor.isInstalled {
            y = addSection("Grok Build", rows: [
                cursorLabelRow(theme: theme),
                navRow("Usage Dashboard", value: "Browser", action: .openCursorUsage, theme: theme),
                navRow("Import Usage CSV…", value: "From disk", action: .importCursorUsage, theme: theme)
            ], into: body, y: y, theme: theme)
        }

        let health = state.health
        var healthRows = [
            healthColumnHeaders(theme: theme),
            healthRow("Codex", statuses: health.codex, theme: theme),
            healthRow("Claude", statuses: health.claude, theme: theme)
        ]
        if !health.cursor.isEmpty {
            healthRows.append(healthRow("Grok Build", statuses: health.cursor, theme: theme))
        }
        healthRows.append(healthRow("App", statuses: [health.notifications], theme: theme))
        y = addSection("Health", rows: healthRows, into: body, y: y, theme: theme)

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        y = addSection("General", rows: [
            navRow("Codex refresh rate", value: "\(state.activeRefreshInterval)s active · \(state.idleRefreshInterval)s idle", action: .editRefresh, theme: theme),
            navRow("Release Notes", value: version, action: .openReleases, theme: theme),
            navRow("Diagnostics", value: "Privacy-safe report", action: .diagnostics, theme: theme),
            navRow("Route B profiles", value: nil, tag: "Preview", action: .routeBView, theme: theme)
        ], into: body, y: y, theme: theme)
        return y
    }

    private func configFolderCount(_ provider: ConfigFolders.Provider) -> String? {
        state.configFolderCounts[provider].flatMap { $0 > 0 ? "\($0)" : nil }
    }

    private func addSection(_ title: String, rows: [SettingsRow], into body: NSView, y: CGFloat, theme: PanelTheme) -> CGFloat {
        let header = makeLabel(title, size: 11, weight: .semibold, color: theme.secondaryText)
        body.place(header, x: inset + 4, y: y, width: 200)
        let groupY = y + header.frame.height + 6
        let height = rows.reduce(0) { $0 + $1.height }
        let group = TileView(frame: NSRect(x: inset, y: groupY, width: contentWidth, height: height), fill: theme.tileFill, border: theme.tileBorder)
        var rowY: CGFloat = 0
        for (index, row) in rows.enumerated() {
            let container = FlippedContainerView(frame: NSRect(x: 0, y: rowY, width: contentWidth, height: row.height))
            row.build(container, contentWidth)
            if index > 0 {
                container.addSubview(HairlineView(frame: NSRect(x: 12, y: 0, width: contentWidth - 12, height: 0.5), color: theme.hairline))
            }
            group.addSubview(container)
            rowY += row.height
        }
        body.addSubview(group)
        return group.frame.maxY + 16
    }

    private func segmentedRow(_ title: String, options: [(String, Bool, SettingsPanelAction)], theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 40) { [weak self] row, width in
            let label = makeLabel(title, size: 12.5, weight: .medium, color: theme.primaryText)
            let controlWidth = max(150, CGFloat(options.count) * 62)
            row.place(label, x: 12, y: (40 - label.frame.height) / 2, width: width - controlWidth - 30)
            let segments = options.map { option in
                SegmentedTabsView.Segment(title: option.0, badge: nil, isSelected: option.1) { self?.actions.performSettingsAction(option.2) }
            }
            row.addSubview(SegmentedTabsView(frame: NSRect(x: width - 12 - controlWidth, y: 8, width: controlWidth, height: 24), theme: theme, segments: segments, fontSize: 11.5))
        }
    }

    private func menuBarPreviewRow(theme: PanelTheme) -> SettingsRow {
        let compact = state.toolbarDisplayStyle == .compact
        let title = MenuBarGlyph.usageTitle(state.menuBarPreview, fontSize: compact ? 11 : 12.5, compact: compact, textColor: theme.primaryText, lowColor: theme.text(.red), separatorColor: theme.secondaryText)
        let text = NSTextField(labelWithAttributedString: title.length == 0 ? NSAttributedString(string: "–") : title)
        text.sizeToFit()
        let chipWidth = text.frame.width + 20
        let chipHeight = max(24, text.frame.height + 8)
        let labelWidth: CGFloat = 70
        let stacked = chipWidth + labelWidth + 36 > contentWidth
        return SettingsRow(height: stacked ? 28 + chipHeight + 8 : max(40, chipHeight + 16)) { row, width in
            let label = makeLabel("Preview", size: 12.5, weight: .medium, color: theme.primaryText)
            let chipY: CGFloat
            if stacked {
                row.place(label, x: 12, y: 8, width: labelWidth)
                chipY = 28
            } else {
                row.place(label, x: 12, y: (row.frame.height - label.frame.height) / 2, width: labelWidth)
                chipY = (row.frame.height - chipHeight) / 2
            }
            let chip = TileView(frame: NSRect(x: max(12, width - 12 - chipWidth), y: chipY, width: chipWidth, height: chipHeight), fill: theme.isDark ? NSColor.black.withAlphaComponent(0.30) : NSColor.black.withAlphaComponent(0.07), cornerRadius: 6)
            chip.place(text, x: 10, y: (chipHeight - text.frame.height) / 2)
            row.addSubview(chip)
        }
    }

    private func toggleRow(_ title: String, detail: String, isOn: Bool, action: SettingsPanelAction, popup: (String, SettingsPanelAction)? = nil, theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 50) { [weak self] row, width in
            let toggle = ToggleSwitch(isOn: isOn, theme: theme, accessibilityLabel: title) { self?.actions.performSettingsAction(action) }
            var rightEdge = width - 12 - toggle.frame.width
            row.place(toggle, x: rightEdge, y: 15)
            if let popup {
                let button = GlassButton(title: popup.0, style: .popup, theme: theme, height: 22, fontSize: 11.5, accessibilityLabel: "Edit \(title)", onPressFrom: { button in
                    self?.actions.performSettingsAction(popup.1, from: button)
                })
                rightEdge -= button.frame.width + 10
                row.place(button, x: rightEdge, y: 14)
            }
            row.place(makeLabel(title, size: 12.5, weight: .medium, color: theme.primaryText), x: 12, y: 8, width: rightEdge - 22)
            row.place(makeLabel(detail, size: 11, color: theme.secondaryText), x: 12, y: 26, width: rightEdge - 22)
        }
    }

    private func popupRow(_ title: String, detail: String, value: String, action: SettingsPanelAction, theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 50) { [weak self] row, width in
            let button = GlassButton(title: value, style: .popup, theme: theme, height: 22, fontSize: 11.5, accessibilityLabel: title, onPressFrom: { button in
                self?.actions.performSettingsAction(action, from: button)
            })
            let rightEdge = width - 12 - button.frame.width
            row.place(button, x: rightEdge, y: 14)
            row.place(makeLabel(title, size: 12.5, weight: .medium, color: theme.primaryText), x: 12, y: 8, width: rightEdge - 22)
            row.place(makeLabel(detail, size: 11, color: theme.secondaryText), x: 12, y: 26, width: rightEdge - 22)
        }
    }

    private func settingsAccountRow(_ account: CodexAccount, theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 42) { [weak self] row, width in
            guard let self else { return }
            let tone: PanelTheme.Tone = account.isActive ? PanelTheme.usageTone(for: account.fiveHourRemaining) : .neutral
            row.addSubview(MonogramView(frame: NSRect(x: 12, y: 9, width: 24, height: 24), text: self.state.label(for: account), fill: account.isActive ? theme.tint(tone) : theme.controlFill, textColor: theme.text(tone)))

            let logout = GlassButton(title: "Log Out", style: .text(theme.text(.red)), theme: theme, height: 24, onPressFrom: { [weak self] button in
                self?.actions.logoutAccount(account.email, button)
            })
            logout.isEnabled = !self.state.isSwitching
            var rightEdge = width - 8
            // A folder's sign-in belongs to that folder; only codex-auth accounts can be removed here.
            if account.configFolder == nil {
                rightEdge -= logout.frame.width
                row.place(logout, x: rightEdge, y: 9)
            }
            let rename = GlassButton(title: "Rename", style: .text(theme.text(.blue)), theme: theme, height: 24, onPressFrom: { [weak self] button in
                self?.actions.editAccountLabel(account.email, button)
            })
            rightEdge -= rename.frame.width + 2
            row.place(rename, x: rightEdge, y: 9)

            let dotSpace: CGFloat = account.isActive ? 14 : 0
            let email = makeLabel(account.email, size: 12.5, weight: .medium, color: theme.primaryText)
            let emailWidth = min(email.frame.width, rightEdge - 8 - 44 - dotSpace)
            email.toolTip = account.email
            row.place(email, x: 44, y: (42 - email.frame.height) / 2, width: emailWidth)
            if account.isActive {
                let dot = DotView(frame: NSRect(x: 44 + emailWidth + 7, y: 18, width: 7, height: 7), color: theme.color(.green))
                dot.toolTip = "Active account"
                row.addSubview(dot)
            }
        }
    }

    private func settingsClaudeRow(_ account: ClaudeAccountSummary, theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 42) { [weak self] row, width in
            guard let self else { return }
            let displayLabel = self.state.label(for: account)
            row.addSubview(MonogramView(frame: NSRect(x: 12, y: 9, width: 24, height: 24), text: String(displayLabel.prefix(1)).uppercased(), fill: theme.tint(.green), textColor: theme.text(.green)))
            var rightEdge = width - 8
            let rename = GlassButton(title: "Rename", style: .text(theme.text(.blue)), theme: theme, height: 24, accessibilityLabel: "Rename Claude account", onPressFrom: { [weak self] button in
                self?.actions.claude.editAccountLabel(account.id, button)
            })
            rightEdge -= rename.frame.width + 2
            row.place(rename, x: rightEdge, y: 9)
            let title = makeLabel(displayLabel, size: 12.5, weight: .medium, color: theme.primaryText)
            let titleWidth = min(title.frame.width, (rightEdge - 52) * 0.45)
            row.place(title, x: 44, y: (42 - title.frame.height) / 2, width: titleWidth)
            let email = makeLabel(account.email, size: 11, color: theme.secondaryText)
            email.toolTip = "\(account.email) · \(account.plan)"
            row.place(email, x: 44 + titleWidth + 6, y: (42 - email.frame.height) / 2 + 1, width: max(0, rightEdge - 8 - (44 + titleWidth + 6) - 14))
            let dot = DotView(frame: NSRect(x: min(email.frame.maxX + 7, rightEdge - 14), y: 18, width: 7, height: 7), color: theme.color(.green))
            dot.toolTip = "Active account"
            row.addSubview(dot)
        }
    }

    private func cursorLabelRow(theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 42) { [weak self] row, width in
            guard let self else { return }
            let rename = GlassButton(title: "Rename", style: .text(theme.text(.blue)), theme: theme, height: 24, accessibilityLabel: "Rename Grok Build display label", onPressFrom: { [weak self] button in
                self?.actions.editCursorLabel(button)
            })
            let x = width - 12 - rename.frame.width
            row.place(rename, x: x, y: 9)
            let label = makeLabel(self.state.cursorDisplayLabel ?? "Display label", size: 12.5, weight: .medium, color: theme.primaryText)
            row.place(label, x: 12, y: (42 - label.frame.height) / 2, width: x - 20)
        }
    }

    private func navRow(_ title: String, value: String?, symbol: String? = nil, tint: PanelTheme.Tone = .neutral, tag: String? = nil, action: SettingsPanelAction, theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 40) { [weak self] row, width in
            let tile = TileView(frame: row.bounds, fill: .clear, cornerRadius: 0, hoverFill: theme.controlFill.withAlphaComponent(0.5), accessibilityLabel: title) { [weak row] in
                self?.actions.performSettingsAction(action, from: row)
            }
            row.addSubview(tile)
            var textX: CGFloat = 12
            if let symbol {
                tile.addSubview(MonogramView(frame: NSRect(x: 12, y: 8, width: 24, height: 24), text: "", fill: theme.tint(tint), textColor: theme.text(tint), symbol: symbol))
                textX = 44
            }
            var rightEdge = width - 12
            if ![.editRefresh, .diagnostics, .claudeTerminalProfile, .codexConfigFolders, .claudeConfigFolders, .antigravityConfigFolders].contains(action) {
                let chevron = SymbolIconView(frame: .zero, symbol: "chevron.right", color: theme.tertiaryText, pointSize: 10, weight: .bold)
                tile.place(chevron, x: rightEdge - 8, y: 14, width: 8, height: 12)
                rightEdge -= 16
            }
            if let tag {
                let tagView = CapsuleTagView(text: tag, theme: theme, foreground: theme.text(.indigo), background: theme.tint(.indigo))
                rightEdge -= tagView.frame.width
                tile.place(tagView, x: rightEdge, y: 11)
                rightEdge -= 8
            }
            let titleLabel = makeLabel(title, size: 12.5, weight: .medium, color: symbol != nil && tint == .blue ? theme.text(.blue) : theme.primaryText)
            tile.place(titleLabel, x: textX, y: (40 - titleLabel.frame.height) / 2, width: min(titleLabel.frame.width + 2, rightEdge - textX))
            if let value {
                let valueLabel = makeLabel(value, size: 11, color: theme.secondaryText, alignment: .right, monospacedDigits: true)
                let valueX = textX + titleLabel.frame.width + 12
                tile.place(valueLabel, x: valueX, y: (40 - valueLabel.frame.height) / 2, width: max(0, rightEdge - valueX))
            }
        }
    }

    private func healthColumnHeaders(theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: 31) { row, width in
            let columns = Self.healthColumns
            let headers = [("Check", columns.check, columns.status), ("Status", columns.status, columns.updated), ("Last updated", columns.updated, width)]
            for (text, x, end) in headers {
                row.place(makeLabel(text, size: 11, weight: .semibold, color: theme.secondaryText), x: x, y: 9, width: end - x - 12)
            }
        }
    }

    private func healthRow(_ group: String, statuses: [HealthStatus], theme: PanelTheme) -> SettingsRow {
        SettingsRow(height: CGFloat(statuses.count) * 22 + 14) { row, width in
            let columns = Self.healthColumns
            let groupLabel = makeLabel(group, size: 12.5, weight: .medium, color: theme.primaryText)
            row.place(groupLabel, x: 12, y: 9, width: 74)
            for (index, status) in statuses.enumerated() {
                let y = 10 + CGFloat(index) * 22
                let title = makeLabel(status.title, size: 11, color: theme.secondaryText)
                title.setAccessibilityElement(false)
                row.place(title, x: columns.check, y: y, width: columns.status - columns.check - 12)
                row.addSubview(DotView(frame: NSRect(x: columns.status, y: y + 5, width: 7, height: 7), color: theme.color(status.tone)))
                let value = makeLabel(status.value, size: 11, weight: .semibold, color: theme.primaryText)
                value.toolTip = status.detail ?? status.value
                value.setAccessibilityElement(true)
                value.setAccessibilityHelp(status.detail)
                let updatedText = status.updatedAt?.formatted(date: .numeric, time: .shortened)
                let accessibilityLabel = "\(group) \(status.title), \(status.value)"
                value.setAccessibilityLabel(accessibilityLabel + (updatedText.map { ", last updated \($0)" } ?? ""))
                row.place(value, x: columns.status + 12, y: y, width: columns.updated - columns.status - 20)
                if let updatedText {
                    let time = makeLabel(updatedText, size: 11, color: theme.secondaryText, monospacedDigits: true)
                    time.toolTip = updatedText
                    time.setAccessibilityElement(false)
                    row.place(time, x: columns.updated, y: y, width: width - columns.updated - 12)
                }
            }
        }
    }

}
