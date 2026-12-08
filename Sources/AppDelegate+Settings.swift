import AppKit
import Foundation

extension AppDelegate {
    func handleSettingsPanelAction(_ action: SettingsPanelAction, from anchor: NSView? = nil) {
        switch action {
        case .usageView:
            clearArmedSwitch()
            accountPanelMode = .usage
            claude.refreshIfNeeded(maximumAge: 30)
        case .addClaudeAccount:
            signInToClaude(email: nil)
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
        case .claudeUsageWeekly:
            preferences.claudeUsageMode = .weekly
            refreshUI()
        case .claudeUsageFiveHour:
            preferences.claudeUsageMode = .fiveHour
            refreshUI()
        case .usageBoth:
            preferences.usageMode = .both
            refreshUI()
        case .usageOff:
            preferences.usageMode = .off
            refreshUI()
        case .claudeUsageBoth:
            preferences.claudeUsageMode = .both
            refreshUI()
        case .claudeUsageOff:
            preferences.claudeUsageMode = .off
            refreshUI()
        case .openCursorUsage:
            NSWorkspace.shared.open(URL(string: "https://cursor.com/dashboard/usage")!)
        case .importCursorUsage:
            chooseCursorUsageCSV()
        case .testCelebration:
            Celebration.celebrate([WatchedLimit(key: "test", title: "Claude 5h", remaining: 100)], anchor: statusItem.button?.window?.frame)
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
        case .toggleAutoSwitch:
            toggleAutoSwitch()
        case .editAutoSwitch:
            showAutoSwitchEditor(from: anchor)
        case .editAutoResume:
            showAutoResumeEditor(from: anchor)
        case .toggleConfirmSwitch:
            toggleConfirmBeforeSwitching()
        case .toggleProtectCodex:
            toggleProtectFrontmostCodex()
        case .editRefresh:
            showRefreshSettingsEditor(from: anchor)
        case .forceRefresh:
            refreshNow()
        case .checkUpdates:
            checkForUpdates(from: anchor)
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
        picker.title = "Import Cursor Usage CSV"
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
                    self?.showAlert(title: "Cursor Usage Imported", message: message)
                case .failure(let error):
                    self?.showAlert(title: "Couldn’t Import Cursor Usage", message: error.localizedDescription)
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

    func accountPopup(width: CGFloat) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: width, height: 26), pullsDown: false)
        for account in toolbarAccounts() {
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
        field.setAccessibilityLabel("Account display label")
        field.stringValue = preferences.displayLabel(for: account)
        field.placeholderString = preferences.defaultLabel(forEmail: account.email)
        accountLabelField = field
        popup?.target = self
        popup?.action = #selector(accountLabelPopupChanged(_:))
        func selectedEmail() -> String {
            (popup?.selectedItem?.representedObject as? String) ?? selected
        }

        showSettingsPopover(from: anchor, title: "Account display label", rows: [popup, field].compactMap { $0 },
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
                self.preferences.setCustomLabel(self.preferences.limitedLabel(value), forEmail: email)
            }
            self.refreshUI()
            return nil
        }
    }

    @objc func accountLabelPopupChanged(_ sender: NSPopUpButton) {
        guard let field = accountLabelField,
              let email = selectedAccountEmail(from: sender),
              let account = accounts.first(where: { $0.email == email }) else { return }
        field.stringValue = preferences.displayLabel(for: account)
        field.placeholderString = preferences.defaultLabel(forEmail: account.email)
    }

    func showRemoveAccountConfirmation(from anchor: NSView?) {
        guard !accounts.isEmpty else { return }
        let popup = accountPopup(width: 292)
        popup.setAccessibilityLabel("Account to remove")
        showSettingsPopover(from: anchor, title: "Remove saved Codex account?", rows: [popup], primary: "Remove", destructive: true) { [weak self] in
            guard let self, let email = self.selectedAccountEmail(from: popup) else { return nil }
            self.runAccountMaintenance(title: "Removing account", args: ["remove", email])
            return nil
        }
    }

    func confirmLogoutAccount(_ email: String, from anchor: NSView) {
        guard accounts.contains(where: { $0.email == email }) else { return }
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

    func showAutoSwitchEditor(from anchor: NSView?) {
        let modePopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 202, height: 26), pullsDown: false)
        addPopupItem(to: modePopup, title: "Off", representedObject: AutoSwitchMode.off.rawValue)
        addPopupItem(to: modePopup, title: "Ask at threshold", representedObject: AutoSwitchMode.ask.rawValue)
        addPopupItem(to: modePopup, title: "Switch at threshold", representedObject: AutoSwitchMode.threshold.rawValue)
        addPopupItem(to: modePopup, title: "Ask at 0%", representedObject: AutoSwitchMode.zero.rawValue)
        selectPopupItem(modePopup, representedObject: preferences.autoSwitchMode.rawValue)

        let threshold = thresholdField(preferences.autoSwitchThreshold)
        let protectCheck = NSButton(checkboxWithTitle: "Pause while Codex is frontmost", target: nil, action: nil)
        protectCheck.state = preferences.protectFrontmostCodex ? .on : .off
        protectCheck.sizeToFit()
        let rows = [settingsRow(label: "Mode", control: modePopup), settingsRow(label: "Threshold %", control: threshold), protectCheck]
        showSettingsPopover(from: anchor, title: "Auto-switch", rows: rows) { [weak self] in
            guard let self else { return nil }
            guard let percent = self.thresholdValue(threshold) else { return "Enter a percentage from 1 to 99." }
            if let raw = modePopup.selectedItem?.representedObject as? String, let mode = AutoSwitchMode(rawValue: raw) {
                self.preferences.autoSwitchMode = mode
            }
            self.preferences.autoSwitchThreshold = percent
            self.preferences.protectFrontmostCodex = protectCheck.state == .on
            self.notifiedAutoSwitchPauseKeys.removeAll()
            if self.preferences.autoSwitchEnabled {
                self.configureNotifications()
                self.checkAutoSwitch()
            }
            return nil
        }
    }

    func showAutoResumeEditor(from anchor: NSView?) {
        let modePopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 202, height: 26), pullsDown: false)
        addPopupItem(to: modePopup, title: "Off", representedObject: AutoResumeMode.off.rawValue)
        addPopupItem(to: modePopup, title: "Ask first", representedObject: AutoResumeMode.ask.rawValue)
        addPopupItem(to: modePopup, title: "Auto after 5s idle", representedObject: AutoResumeMode.idle5.rawValue)
        addPopupItem(to: modePopup, title: "Auto after 10s idle", representedObject: AutoResumeMode.idle10.rawValue)
        addPopupItem(to: modePopup, title: "Always auto-resume", representedObject: AutoResumeMode.always.rawValue)
        selectPopupItem(modePopup, representedObject: preferences.autoResumeMode.rawValue)

        let prompt = NSTextField(frame: NSRect(x: 0, y: 0, width: 202, height: 24))
        prompt.stringValue = preferences.autoResumePrompt
        let rows = [settingsRow(label: "Mode", control: modePopup), settingsRow(label: "Prompt", control: prompt)]
        showSettingsPopover(from: anchor, title: "Auto-resume", rows: rows) { [weak self] in
            guard let self else { return nil }
            if let raw = modePopup.selectedItem?.representedObject as? String, let mode = AutoResumeMode(rawValue: raw) {
                self.preferences.autoResumeMode = mode
            }
            self.preferences.autoResumePrompt = prompt.stringValue
            if self.preferences.autoResumeMode != .off { self.configureNotifications() }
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
        guard !isRedeemingReset else { return }
        runAccountMaintenance(title: "Adding account", args: ["login"], restartAfterSuccess: true)
    }

    @objc func addAccountDeviceCode() {
        let path = commands.codexAuthPath() ?? "codex-auth"
        guard let restartPath = Bundle.main.executableURL?.path else { return }
        let setupCommand = commands.shellEnvironmentSetupCommand()
        let script = """
        tell application "Terminal"
          activate
          do script "\(setupCommand); \(CodexCommands.shellEscaped(path)) login --device-auth && \(CodexCommands.shellEscaped(restartPath)) --restart-desktop; echo; echo 'Codex account login finished and Codex App was relaunched. You can close this window.'"
        end tell
        """
        let result = commands.run("/usr/bin/osascript", ["-e", script])
        if result.status != 0 {
            showAlert(title: "Device-code login failed", message: result.output)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.refreshAccounts(force: true)
        }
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

    @objc func toggleAutoSwitch() {
        preferences.autoSwitchEnabled.toggle()
        if preferences.autoSwitchEnabled {
            configureNotifications()
            checkAutoSwitch()
        }
        refreshUI()
    }

    @objc func toggleConfirmBeforeSwitching() {
        preferences.confirmBeforeSwitching.toggle()
        clearArmedSwitch()
        refreshUI()
    }

    @objc func toggleProtectFrontmostCodex() {
        preferences.protectFrontmostCodex.toggle()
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
        if let active = accounts.first(where: { $0.isActive }) {
            sendUsageReminder(account: active, metric: "5hr", percent: active.fiveHourRemaining ?? preferences.reminderThreshold, completion: completion)
        } else {
            sendNotification(
                title: "Codex usage reminder",
                subtitle: "No active account",
                body: "Open the switcher after adding a Codex account.",
                completion: completion
            )
        }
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
