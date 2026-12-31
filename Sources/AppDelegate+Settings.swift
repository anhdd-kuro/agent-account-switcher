import AppKit
import Foundation
import UniformTypeIdentifiers

extension AppDelegate {
    func handleSettingsPanelAction(_ action: SettingsPanelAction, from anchor: NSView? = nil) {
        switch action {
        case .usageView:
            clearArmedSwitch()
            accountPanelMode = .usage
            claude.refreshIfNeeded(maximumAge: 30)
        case .addClaudeAccount:
            signInToClaude(email: nil)
        case .openClaudePersonalInTerminal:
            requestClaudeProfile(.personal, openInTerminal: true)
        case .openClaudeTeamInTerminal:
            requestClaudeProfile(.team, openInTerminal: true)
        case .analyticsView:
            clearArmedSwitch()
            accountPanelMode = .analytics
            if !demoMode { analytics.refresh() }
        case .settingsView:
            accountPanelMode = .settings
        case .routeBView:
            accountPanelMode = .routeB
        case .resetCreditsView:
            accountPanelMode = .resets
            refreshResetCreditsIfNeeded(force: false)
        case .addAccount:
            addAccountBrowser()
        case .addDeviceAccount:
            addAccountDeviceCode()
        case .editLabels:
            showAccountLabelEditor(email: nil, from: anchor)
        case .removeAccount:
            showRemoveAccountConfirmation(from: anchor)
        case .usageWeekly:
            preferences.usageMode = .weekly
            refreshUI()
        case .usageFiveHour:
            preferences.usageMode = .fiveHour
            refreshUI()
        case .usageBoth:
            preferences.usageMode = .both
            refreshUI()
        case .usageOff:
            preferences.usageMode = .off
            refreshUI()
        case .claudeUsageWeekly:
            preferences.claudeUsageMode = .weekly
            refreshUI()
        case .claudeUsageFiveHour:
            preferences.claudeUsageMode = .fiveHour
            refreshUI()
        case .claudeUsageBoth:
            preferences.claudeUsageMode = .both
            refreshUI()
        case .claudeUsageOff:
            preferences.claudeUsageMode = .off
            refreshUI()
        case .connectClaudeUsage:
            showClaudeUsageSetup(from: anchor, connect: true)
        case .disconnectClaudeUsage:
            showClaudeUsageSetup(from: anchor, connect: false)
        case .claudeQuotaSettings:
            showClaudeQuotaSettings(from: anchor)
        case .claudeTerminalProfile:
            showClaudeTerminalProfile(from: anchor)
        case .codexConfigFolders:
            showConfigFolders(.codex, from: anchor)
        case .claudeConfigFolders:
            showConfigFolders(.claude, from: anchor)
        case .antigravityConfigFolders:
            showConfigFolders(.antigravity, from: anchor)
        case .testCelebration:
            Celebration.celebrate([WatchedLimit(key: "test", title: "Codex 5h", remaining: 100)], anchor: statusItem.button?.window?.frame)
        case .toggleReopenOnSameDesktop:
            SpaceRestorer.isEnabled.toggle()
            refreshUI()
        case .toggleToastOnReset:
            Celebration.toastEnabled.toggle()
            refreshUI()
        case .toggleConfettiOnReset:
            Celebration.confettiEnabled.toggle()
            refreshUI()
        case .styleDetailed:
            preferences.toolbarDisplayStyle = .detailed
            refreshUI()
        case .styleCompact:
            preferences.toolbarDisplayStyle = .compact
            refreshUI()
        case .toggleLaunchAtLogin:
            toggleLaunchAtLogin()
        case .toggleUsageReminder:
            toggleUsageReminder()
        case .editUsageReminder:
            showUsageReminderEditor(from: anchor)
        case .toggleConfirmSwitch:
            toggleConfirmBeforeSwitching()
        case .cancelSwitchConfirmation:
            clearArmedSwitch()
        case .editRefresh:
            showRefreshSettingsEditor(from: anchor)
        case .forceRefresh:
            refreshNow()
        case .openReleases:
            NSWorkspace.shared.open(URL(string: "https://github.com/anhdd-kuro/agent-account-switcher/releases")!)
        case .openClaudeUsage:
            openClaudeUsage()
        case .openCursorUsage:
            NSWorkspace.shared.open(URL(string: "https://cursor.com/dashboard/usage")!)
        case .importCursorUsage:
            chooseCursorUsageCSV()
        case .cleanBackups:
            cleanAccountBackups()
        case .diagnostics:
            showDiagnostics(from: anchor)
        case .quit:
            NSApp.terminate(nil)
        }
        if accountPanel?.isVisible == true {
            refreshAccountPanelContentIfVisible()
        }
    }

    func chooseCursorUsageCSV() {
        closeAccountPanel()
        let picker = NSOpenPanel()
        picker.title = "Import Grok Build Usage CSV"
        picker.prompt = "Import"
        picker.allowedContentTypes = [.commaSeparatedText]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        picker.begin { [weak self] response in
            guard response == .OK, let url = picker.url, let self else { return }
            self.analytics.importCursorCSV(at: url) { [weak self] result in
                switch result {
                case .success(let count):
                    let message = count == 1 ? "Read 1 token usage row." : "Read \(count) token usage rows."
                    self?.showAlert(title: "Grok Build Usage Imported", message: message)
                case .failure(let error):
                    self?.showAlert(title: "Couldn’t Import Grok Build Usage", message: error.localizedDescription)
                }
            }
        }
    }

    func selectRouteBProfile(_ profileID: String) {
        guard routeBProviderProfiles.contains(where: { $0.id == profileID }) else { return }
        UserDefaults.standard.set(profileID, forKey: selectedRouteBProfileDefaultsKey)
        if accountPanel?.isVisible == true {
            refreshAccountPanelContentIfVisible()
        }
    }

    func accountPopup(width: CGFloat, savedOnly: Bool = false) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: width, height: 26), pullsDown: false)
        for account in toolbarAccounts() where !savedOnly || account.configFolder == nil {
            addPopupItem(
                to: popup,
                title: "\(toolbarLabel(for: account))  \(preferences.compactEmail(account.email))",
                representedObject: account.email
            )
        }
        if let active = accounts.first(where: { $0.isActive }) {
            popup.selectItem(withTitle: "\(toolbarLabel(for: active))  \(preferences.compactEmail(active.email))")
        }
        return popup
    }

    func refreshIntervalPopup(width: CGFloat, values: [Int], selected: Int) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: width, height: 26), pullsDown: false)
        for value in values {
            addPopupItem(to: popup, title: "\(value)s", representedObject: value)
        }
        popup.selectItem(withTitle: "\(selected)s")
        return popup
    }

    func addPopupItem(to popup: NSPopUpButton, title: String, representedObject: Any) {
        popup.addItem(withTitle: title)
        popup.lastItem?.representedObject = representedObject
    }

    func selectPopupItem(_ popup: NSPopUpButton, representedObject: Any) {
        for item in popup.itemArray where String(describing: item.representedObject ?? "") == String(describing: representedObject) {
            popup.select(item)
            return
        }
    }

    func selectedAccountEmail(from popup: NSPopUpButton) -> String? {
        popup.selectedItem?.representedObject as? String
    }

    func settingsRow(label: String, control: NSView) -> NSView {
        let row = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: 90 + control.frame.width, height: 26))
        let caption = NSTextField(labelWithString: label)
        caption.font = .systemFont(ofSize: 12)
        caption.sizeToFit()
        row.place(caption, x: 0, y: (26 - caption.frame.height) / 2, width: 82)
        control.setAccessibilityLabel(label)
        row.place(control, x: 90, y: (26 - control.frame.height) / 2)
        return row
    }

    func showAccountLabelEditor(email: String?, from anchor: NSView?) {
        guard !accounts.isEmpty else { return }
        let popup = email == nil ? accountPopup(width: 292) : nil
        let selected = email ?? popup.flatMap(selectedAccountEmail(from:))
        guard let selected, let account = accounts.first(where: { $0.email == selected }) else { return }

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 292, height: 24))
        field.setAccessibilityLabel("Account alias")
        field.stringValue = preferences.customLabel(forEmail: account.email) ?? ""
        field.placeholderString = account.email
        accountLabelField = field
        popup?.target = self
        popup?.action = #selector(accountLabelPopupChanged(_:))
        func selectedEmail() -> String {
            (popup?.selectedItem?.representedObject as? String) ?? selected
        }

        showSettingsPopover(from: anchor, title: "Account alias", rows: [popup, field].compactMap { $0 },
                            extra: (title: "Clear", run: { [weak self] in
            self?.preferences.clearCustomLabel(forEmail: selectedEmail())
            self?.refreshUI()
            self?.dismissSettingsPopover()
        })) { [weak self] in
            guard let self else { return nil }
            let email = selectedEmail()
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                self.preferences.clearCustomLabel(forEmail: email)
            } else {
                self.preferences.setCustomLabel(String(value.prefix(32)), forEmail: email)
            }
            self.refreshUI()
            return nil
        }
    }

    @objc func accountLabelPopupChanged(_ sender: NSPopUpButton) {
        guard let field = accountLabelField,
              let email = selectedAccountEmail(from: sender),
              let account = accounts.first(where: { $0.email == email }) else { return }
        field.stringValue = preferences.customLabel(forEmail: account.email) ?? ""
        field.placeholderString = account.email
    }

    func showClaudeLabelEditor(id: String, from anchor: NSView) {
        let saved = ClaudeUsageImport.Account.allCases.compactMap(preferences.savedClaudeProfile)
        guard let account = (claude.accounts + saved + claudeFolderAccounts.map(\.account)).first(where: { $0.id == id }) else { return }
        showLocalLabelEditor(label: preferences.claudeDisplayLabels[id], defaultLabel: account.title, from: anchor) { [weak self] label in
            self?.preferences.claudeDisplayLabels[id] = label
            self?.refreshUI()
        }
    }

    func showCursorLabelEditor(from anchor: NSView) {
        showLocalLabelEditor(label: preferences.cursorDisplayLabel, defaultLabel: "Grok Build", from: anchor) { [weak self] label in
            self?.preferences.cursorDisplayLabel = label
        }
    }

    func showAntigravityLabelEditor(id: String, from anchor: NSView) {
        let defaultLabel: String
        if let account = antigravity.state.accounts.first(where: { $0.id == id }) {
            defaultLabel = account.title
        } else if id == AntigravityAccount.defaultID {
            defaultLabel = "Antigravity"
        } else {
            return
        }
        showLocalLabelEditor(label: preferences.antigravityDisplayLabels[id], defaultLabel: defaultLabel, from: anchor) { [weak self] label in
            self?.preferences.antigravityDisplayLabels[id] = label
            self?.refreshUI()
        }
    }

    private func showLocalLabelEditor(label: String?, defaultLabel: String, from anchor: NSView, save: @escaping (String?) -> Void) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 292, height: 24))
        field.setAccessibilityLabel("Display label")
        field.placeholderString = defaultLabel
        field.stringValue = label ?? ""
        showSettingsPopover(from: anchor, title: "Display label", rows: [field], extra: (title: "Clear", run: { [weak self] in
            save(nil)
            self?.dismissSettingsPopover()
        })) {
            let label = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            save(label.isEmpty ? nil : String(label.prefix(32)))
            return nil
        }
    }

    func showRemoveAccountConfirmation(from anchor: NSView?) {
        guard !accounts.isEmpty else { return }
        let popup = accountPopup(width: 292, savedOnly: true)
        popup.setAccessibilityLabel("Account to remove")
        showSettingsPopover(from: anchor, title: "Remove saved Codex account?", rows: [popup], primary: "Remove", destructive: true) { [weak self] in
            guard let self, let email = self.selectedAccountEmail(from: popup) else { return nil }
            self.runAccountMaintenance(title: "Removing account", args: ["remove", email])
            return nil
        }
    }

    func confirmLogoutAccount(_ email: String, from anchor: NSView) {
        guard accounts.contains(where: { $0.email == email && $0.configFolder == nil }) else { return }
        let accountLabel = settingsPopoverMessage("Remove the saved Codex login for \(email) from this Mac?", width: 292)
        showSettingsPopover(from: anchor, title: "Log out of this account?", rows: [accountLabel], primary: "Log Out", destructive: true) { [weak self] in
            self?.runAccountMaintenance(title: "Logging out", args: ["remove", email])
            return nil
        }
    }

    func showUsageReminderEditor(from anchor: NSView?) {
        let notifyCheck = NSButton(checkboxWithTitle: "Notify on low usage", target: nil, action: nil)
        notifyCheck.state = preferences.remindersEnabled ? .on : .off
        notifyCheck.sizeToFit()

        let notifyField = thresholdField(preferences.reminderThreshold)
        showSettingsPopover(from: anchor, title: "Usage reminder", rows: [notifyCheck, settingsRow(label: "Threshold %", control: notifyField)],
                            extra: (title: "Test", run: { [weak self, weak anchor] in self?.testUsageReminder(from: anchor) })) { [weak self] in
            guard let self else { return nil }
            guard let percent = self.thresholdValue(notifyField) else { return "Enter a percentage from 1 to 99." }
            self.preferences.remindersEnabled = notifyCheck.state == .on
            self.preferences.reminderThreshold = percent
            if self.preferences.remindersEnabled { self.configureNotifications() }
            self.checkUsageReminder()
            return nil
        }
    }

    func showRefreshSettingsEditor(from anchor: NSView?) {
        let active = refreshIntervalPopup(width: 120, values: [5, 15, 30, 60], selected: preferences.activeRefreshInterval)
        let idle = refreshIntervalPopup(width: 120, values: [15, 30, 60], selected: preferences.idleRefreshInterval)
        let rows = [settingsRow(label: "Codex active", control: active), settingsRow(label: "Idle", control: idle)]
        showSettingsPopover(from: anchor, title: "Refresh rate", rows: rows) { [weak self] in
            guard let active = active.selectedItem?.representedObject as? Int,
                  let idle = idle.selectedItem?.representedObject as? Int else { return "Choose both refresh intervals." }
            self?.preferences.activeRefreshInterval = active
            self?.preferences.idleRefreshInterval = idle
            return nil
        }
    }

    private func thresholdField(_ percent: Int) -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 70, height: 24))
        field.stringValue = String(percent)
        return field
    }

    private func thresholdValue(_ field: NSTextField) -> Int? {
        guard let value = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...99).contains(value) else { return nil }
        return value
    }

    @objc func addAccountBrowser() {
        guard !demoMode else { return }
        guard !isRedeemingReset else { return }
        runAccountMaintenance(title: "Adding account", args: ["login"], restartAfterSuccess: true)
    }

    @objc func addAccountDeviceCode() {
        guard !demoMode else { return }
        runAccountMaintenance(title: "Adding account", args: ["login", "--device-auth"], restartAfterSuccess: true)
    }

    @objc func toggleUsageReminder() {
        preferences.remindersEnabled.toggle()
        if preferences.remindersEnabled {
            configureNotifications()
            checkUsageReminder()
        } else {
            notifiedLowUsageKeys.removeAll()
        }
        refreshUI()
    }

    @objc func toggleConfirmBeforeSwitching() {
        preferences.confirmBeforeSwitching.toggle()
        clearArmedSwitch()
        refreshUI()
    }

    func testUsageReminder(from anchor: NSView?) {
        let message = settingsPopoverMessage("Sending test notification…", width: 292)
        let pending = showSettingsPopover(from: anchor, title: "Usage reminder", rows: [message], primary: nil, cancel: "Close")
        let completion: (String?) -> Void = { [weak self, weak anchor, weak pending] error in
            guard let self, let pending, pending === self.settingsPopover, pending.isShown else { return }
            let result = self.settingsPopoverMessage(error ?? "Test notification sent.", width: 292)
            self.showSettingsPopover(from: anchor, title: "Usage reminder", rows: [result],
                                     primary: error == nil ? nil : "Open Settings", cancel: "Close") { [weak self] in
                self?.openNotificationSettings()
                return nil
            }
        }
        sendNotification(title: "Usage reminder", subtitle: "Test notification", body: "AI Account Switcher can send reminders.", completion: completion)
    }

    @objc func cleanAccountBackups() {
        runAccountMaintenance(title: "Cleaning backups", args: ["clean"])
    }

    @objc func toggleLaunchAtLogin() {
        do {
            if launchAtLoginEnabled() {
                try removeLaunchAgent()
            } else {
                try installLaunchAgent()
            }
        } catch {
            showAlert(title: "Launch at Login failed", message: error.localizedDescription)
        }
        refreshUI()
    }
}

extension AppDelegate: NSPopoverDelegate {
    @discardableResult
    func showSettingsPopover(from anchor: NSView?, title: String, width: CGFloat = 320, rows: [NSView],
                             primary: String? = "Save", cancel: String = "Cancel",
                             extra: (title: String, run: () -> Void)? = nil, destructive: Bool = false,
                             submit: @escaping () -> String? = { nil }) -> NSPopover? {
        guard let anchor, let window = anchor.window, window === accountPanel, window.isVisible else { return nil }
        let theme = PanelTheme.current(for: anchor.effectiveAppearance)
        let content = SettingsPopoverContent(title: title, width: width, rows: rows, primary: primary, cancel: cancel,
                                             extra: extra, destructive: destructive, theme: theme, submit: submit)
        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.appearance = anchor.effectiveAppearance
        popover.delegate = self
        popover.contentViewController = content
        popover.contentSize = content.preferredContentSize
        content.close = { [weak self, weak popover] in
            guard let self, let popover, popover === self.settingsPopover else { return }
            self.dismissSettingsPopover()
        }
        content.resize = { [weak popover] in popover?.contentSize = $0 }

        let previous = settingsPopover
        settingsPopover = popover
        currentAccountPanelView?.setSettingsPopover(popover)
        previous?.close()
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        if !popover.isShown { dismissSettingsPopover() }
        return popover.isShown ? popover : nil
    }

    func settingsPopoverMessage(_ text: String, width: CGFloat) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: 12)
        let height = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 300)).height ?? 20
        field.frame.size = NSSize(width: width, height: ceil(height))
        return field
    }

    func dismissSettingsPopover() {
        let popover = settingsPopover
        settingsPopover = nil
        popover?.close()
        currentAccountPanelView?.setSettingsPopover(nil)
        refreshAccountPanelContentIfVisible()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover, popover === settingsPopover else { return }
        settingsPopover = nil
        currentAccountPanelView?.setSettingsPopover(nil)
        refreshAccountPanelContentIfVisible()
    }
}
