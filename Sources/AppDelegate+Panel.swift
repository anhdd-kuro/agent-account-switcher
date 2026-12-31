import AppKit
import Foundation

extension AppDelegate {
    func installPanelDismissHandlers() {
        didResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.accountPanel?.isVisible == true, self.mouseIsOverStatusButton() {
                self.suppressStatusToggleOpenUntil = Date().addingTimeInterval(0.5)
            }
            self.closeAccountPanel()
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            if self.accountPanel?.isVisible == true, self.mouseIsOverStatusButton() {
                self.suppressStatusToggleOpenUntil = Date().addingTimeInterval(0.5)
                self.closeAccountPanel()
            }
            return event
        }

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.accountPanel?.isVisible == true, self.mouseIsOverStatusButton() {
                    self.suppressStatusToggleOpenUntil = Date().addingTimeInterval(0.5)
                }
                self.closeAccountPanel()
            }
        }
    }

    @objc func toggleAccountPanel() {
        if accountPanel?.isVisible == true {
            closeAccountPanel()
            return
        }
        if let suppressUntil = suppressStatusToggleOpenUntil, Date() < suppressUntil {
            suppressStatusToggleOpenUntil = nil
            return
        }
        showAccountPanel()
    }

    func mouseIsOverStatusButton() -> Bool {
        guard let button = statusItem.button,
              let window = button.window else {
            return false
        }
        let buttonFrameInWindow = button.convert(button.bounds, to: nil)
        let buttonFrame = window.convertToScreen(buttonFrameInWindow).insetBy(dx: -6, dy: -6)
        return buttonFrame.contains(NSEvent.mouseLocation)
    }

    func showAccountPanel() {
        accountPanelMode = .usage
        claude.refreshIfNeeded(maximumAge: 30)
        presentPanel(mode: .usage)
        let isStale = lastUpdatedAt.map { Date().timeIntervalSince($0) > 10 } ?? true
        if isStale {
            refreshAccounts(force: true)
        }
    }

    func showSettingsPanel() { presentPanel(mode: .settings) }

    func showRouteBPanel() { presentPanel(mode: .routeB) }

    func presentPanel(mode: AccountPanelMode) {
        dismissSettingsPopover()
        accountPanelMode = mode
        let panel = accountPanel ?? makeAccountPanel()
        accountPanel = panel
        refreshAccountPanelContent(force: true)
        refreshNotificationHealth(rebuildVisiblePanel: true)
        positionAccountPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func makeAccountPanel() -> NSPanel {
        let panel = AccountFloatingPanel(
            contentRect: NSRect(origin: .zero, size: currentAccountPanelSize()),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

    func currentAccountPanelSize() -> NSSize {
        if let size = accountPanel?.contentViewController?.view.frame.size, size.width > 0, size.height > 0 {
            return size
        }
        return AccountSwitcherPanelView.preferredSize(mode: accountPanelMode, accountCount: toolbarAccounts().count)
    }

    var currentAccountPanelView: AccountSwitcherPanelView? {
        accountPanel?.contentViewController?.view as? AccountSwitcherPanelView
    }

    func refreshAccountPanelContent(force: Bool = false) {
        let previousView = currentAccountPanelView
        // The More menu and its popovers need the original anchor until they close.
        guard settingsPopover == nil, previousView?.keepsInteractionAnchor != true else { return }
        let state = AccountPanelState(
            accounts: toolbarAccounts(), activeAccount: accounts.first(where: \.isActive), mode: accountPanelMode,
            lastUpdatedText: lastUpdatedText(), lastError: lastError, codexUsageError: codexUsageError,
            failedSavedQuotaEmails: failedSavedQuotaEmails,
            isSwitching: isSwitching, isRedeemingReset: isRedeemingReset,
            launchAtLoginEnabled: launchAtLoginEnabled(), remindersEnabled: preferences.remindersEnabled,
            reminderThreshold: preferences.reminderThreshold,
            confirmBeforeSwitching: demoScenario == "four" ? true : preferences.confirmBeforeSwitching,
            armedSwitchEmail: demoScenario == "four" ? "creative@example.com" : armedSwitchEmail,
            resetCreditsByEmail: resetCreditsByEmail,
            cachedResetBalancesByEmail: codexResetBalanceCache.balances(for: demoMode || accountPanelMode != .resets ? [] : accounts),
            health: panelHealth(),
            routeBProfiles: routeBProviderProfiles,
            selectedRouteBProfileID: UserDefaults.standard.string(forKey: selectedRouteBProfileDefaultsKey),
            usageMode: preferences.usageMode, claudeUsageMode: preferences.claudeUsageMode,
            toolbarDisplayStyle: preferences.toolbarDisplayStyle,
            activeRefreshInterval: preferences.activeRefreshInterval, idleRefreshInterval: preferences.idleRefreshInterval,
            accountLabels: Dictionary(uniqueKeysWithValues: accounts.map { ($0.email, toolbarLabel(for: $0)) }),
            codexAliases: preferences.accountLabels(),
            claudeDisplayLabels: preferences.claudeDisplayLabels, cursorDisplayLabel: preferences.cursorDisplayLabel,
            claude: ClaudePanelState(accounts: claude.accounts, lastError: claude.lastError, updatedText: claude.updatedText,
                                     usageByAccount: Dictionary(uniqueKeysWithValues: ClaudeUsageImport.Account.allCases.compactMap { account in
                                         claudeQuota(for: account).map { (account, $0) }
                                     }), usageConnected: claudeUsageConnected,
                                     usageAvailable: claudeAvailableForUsage, pendingProfile: pendingClaudeProfile?.account,
                                     profileProgressText: pendingClaudeProfile?.progressText,
                                     isSigningIn: pendingClaudeProfile?.loginDeadline != nil,
                                     profiles: Dictionary(uniqueKeysWithValues: ClaudeUsageImport.Account.allCases.compactMap { account in
                                         preferences.savedClaudeProfile(for: account).map { (account, $0) }
                                     }), terminalProfileLinked: preferences.claudeTerminalProfileEnabled,
                                     folders: claudeFolderAccounts.map { ClaudeFolderAccount(account: $0.account, usage: $0.currentUsage()) },
                                     menuBarFolderIDs: Set(claudeFolderAccounts.map(\.account.id).filter(preferences.showsClaudeFolderInMenuBar))),
            codexUsageByEmail: codexUsageCache.snapshots(for: demoMode ? [] : accounts)
                .merging(directUsageSnapshotsByEmail) { _, live in live },
            cursor: cursor.state,
            openCode: OpenCodeUsageState(isInstalled: openCode.state.isInstalled, usage: openCode.state.usage?.current(), error: openCode.state.error),
            showsOpenCodeInMenuBar: preferences.showsOpenCodeInMenuBar,
            antigravity: antigravity.state.current(),
            antigravityDisplayLabels: preferences.antigravityDisplayLabels,
            menuBarAntigravityIDs: preferences.menuBarAntigravityIDs,
            configFolderCounts: Dictionary(uniqueKeysWithValues: ConfigFolders.Provider.allCases.map { ($0, configFolders($0).count) }),
            menuBarCodexEmails: Set(menuBarCodexAccounts().map(\.email)),
            menuBarClaudeAccounts: Set(ClaudeUsageImport.Account.allCases.filter(showsClaudeInMenuBar)),
            menuBarPreview: menuBarUsageParts(showProgress: false).map(\.part),
            analytics: AnalyticsPanelState(snapshot: analytics.snapshot, status: analytics.status, period: analytics.period),
            toastOnReset: Celebration.toastEnabled, confettiOnReset: Celebration.confettiEnabled,
            reopenOnSameDesktop: SpaceRestorer.isEnabled
        )
        if !force, state == lastPanelState, accountPanel?.contentViewController != nil { return }
        lastPanelState = state
        let actions = AccountPanelActions(
            switchAccount: { [weak self] in self?.handlePanelSwitchRequest($0) },
            logoutAccount: { [weak self] in self?.confirmLogoutAccount($0, from: $1) },
            refresh: { [weak self] in self?.refreshNow() },
            editAccountLabel: { [weak self] in self?.showAccountLabelEditor(email: $0, from: $1) },
            editCursorLabel: { [weak self] in self?.showCursorLabelEditor(from: $0) },
            setCodexInMenuBar: { [weak self] in
                self?.preferences.setCodexQuotaInMenuBar($1, for: $0)
                self?.refreshUI()
            },
            setOpenCodeInMenuBar: { [weak self] in
                self?.preferences.showsOpenCodeInMenuBar = $0
                self?.refreshUI()
            },
            editAntigravityLabel: { [weak self] in self?.showAntigravityLabelEditor(id: $0, from: $1) },
            setAntigravityInMenuBar: { [weak self] in
                self?.preferences.setAntigravityInMenuBar($1, for: $0)
                self?.refreshUI()
            },
            showResetCredits: { [weak self] in self?.showResetCreditsPanel() },
            redeemResetCredit: { [weak self] in self?.redeemResetCreditFromPanel(email: $0, creditID: $1) },
            selectRouteBProfile: { [weak self] in self?.selectRouteBProfile($0) },
            settingsAction: { [weak self] in self?.handleSettingsPanelAction($0, from: $1) },
            panelInteractionEnded: { [weak self] in self?.refreshAccountPanelContentIfVisible() },
            close: { NSApp.terminate(nil) },
            claude: ClaudePanelActions(
                signIn: { [weak self] in self?.signInToClaude(email: $0) },
                editAccountLabel: { [weak self] in self?.showClaudeLabelEditor(id: $0, from: $1) },
                switchProfile: { [weak self] in self?.requestClaudeProfile($0) },
                setInMenuBar: { [weak self] in
                    self?.preferences.setClaudeQuotaInMenuBar($1, for: $0)
                    self?.refreshUI()
                },
                setFolderInMenuBar: { [weak self] in
                    self?.preferences.setClaudeFolderInMenuBar($1, for: $0)
                    self?.refreshUI()
                }
            ),
            analytics: AnalyticsPanelActions(selectPeriod: { [weak self] in self?.analytics.select($0) },
                                            refresh: { [weak self] in self?.analytics.refresh() })
        )
        let panel = AccountSwitcherPanelView(state: state, actions: actions)
        let controller = NSViewController()
        controller.view = panel
        accountPanel?.contentViewController = controller
        accountPanel?.setContentSize(panel.frame.size)
        if let previousView, previousView.state.mode == state.mode, state.mode == .settings {
            panel.restoreBodyScroll(to: previousView.bodyScrollOffset)
        }
        if accountPanel?.isVisible == true { positionAccountPanel() }
    }

    func handlePanelSwitchRequest(_ email: String) {
        guard !isSwitching, !isRedeemingReset else { return }
        if preferences.confirmBeforeSwitching, armedSwitchEmail != email {
            armSwitchConfirmation(for: email)
            return
        }

        clearArmedSwitch()
        closeAccountPanel()
        switchTo(query: email)
    }

    func armSwitchConfirmation(for email: String) {
        armedSwitchClearWorkItem?.cancel()
        armedSwitchEmail = email
        refreshAccountPanelContentIfVisible()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.armedSwitchEmail == email else { return }
            self.armedSwitchEmail = nil
            if self.accountPanel?.isVisible == true {
                self.refreshAccountPanelContentIfVisible()
            }
        }
        armedSwitchClearWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: workItem)
    }

    func clearArmedSwitch() {
        armedSwitchClearWorkItem?.cancel()
        armedSwitchClearWorkItem = nil
        armedSwitchEmail = nil
    }

    func panelHealth() -> PanelHealth {
        // Never resolve codex-auth here: this runs on the main thread for every panel build.
        let codexAuthOK = commands.cachedPath != nil
        if !codexAuthOK {
            resolveCodexAuthPathInBackground()
        }
        let authStillChecking = !codexAuthOK && !codexAuthResolveFinished
        let codexAppOK = FileManager.default.fileExists(atPath: DesktopApplication.path)
        let codexRefresh: (value: String, tone: PanelTheme.Tone)
        if isRefreshing {
            codexRefresh = ("Refreshing", .orange)
        } else if lastError != nil {
            codexRefresh = ("Unavailable", .red)
        } else if let lastUpdatedAt {
            codexRefresh = Date().timeIntervalSince(lastUpdatedAt) >= 600 ? ("Stale", .orange) : ("Ready", .green)
        } else {
            codexRefresh = ("Waiting", .orange)
        }
        let claudeCLIAvailable = claudeAvailableForUsage
        let claudeSession: (value: String, tone: PanelTheme.Tone)
        if !claudeCLIAvailable {
            claudeSession = ("No CLI", .red)
        } else if claude.isRefreshing {
            claudeSession = ("Checking", .orange)
        } else if claude.lastError != nil {
            claudeSession = ("Unavailable", .orange)
        } else if claude.active != nil {
            claudeSession = ("Signed in", .green)
        } else {
            claudeSession = ("Signed out", .neutral)
        }
        let active = accounts.first(where: \.isActive)
        let usageStatus: HealthStatus
        if let active, directUsageSnapshotsByEmail[active.email] != nil {
            usageStatus = HealthStatus(title: "Usage", value: "Ready", tone: .green, updatedAt: lastDirectUsageRefreshAt)
        } else if isRefreshingResetCredits {
            usageStatus = HealthStatus(title: "Usage", value: "Checking", tone: .orange)
        } else if let active {
            let resetStatus = resetCreditsByEmail[active.email]
            usageStatus = HealthStatus(title: "Usage", value: resetStatus?.needsLogin == true ? "Sign in" : "Unavailable",
                                       tone: .orange, detail: codexUsageError ?? resetStatus?.lastError)
        } else {
            usageStatus = HealthStatus(title: "Usage", value: "No account", tone: .neutral)
        }
        let claudeUsageStatus: HealthStatus
        let latestClaudeUsage = ClaudeUsageImport.Account.allCases.compactMap { claudeQuota(for: $0)?.observedAt }.max()
        if isRefreshingClaudeQuota {
            claudeUsageStatus = HealthStatus(title: "Usage", value: "Refreshing", tone: .orange, updatedAt: latestClaudeUsage)
        } else if let claudeQuotaRefreshError {
            claudeUsageStatus = HealthStatus(title: "Usage", value: "Refresh failed", tone: .orange,
                                             detail: claudeQuotaRefreshError, updatedAt: latestClaudeUsage)
        } else if let latestClaudeUsage {
            claudeUsageStatus = HealthStatus(title: "Usage", value: "Ready", tone: .green, updatedAt: latestClaudeUsage)
        } else if claudeUsageConnected {
            claudeUsageStatus = HealthStatus(title: "Usage", value: "Waiting", tone: .orange,
                                             detail: "Waiting for a Claude Code reply with plan limits. Project or managed status lines may override this setting.")
        } else {
            claudeUsageStatus = HealthStatus(title: "Usage", value: "On Claude", tone: .neutral)
        }
        return PanelHealth(
            codex: [
                HealthStatus(
                    title: "codex-auth",
                    value: codexAuthOK ? "OK" : (authStillChecking ? "Checking" : "Missing"),
                    tone: codexAuthOK ? .green : (authStillChecking ? .orange : .red)
                ),
                HealthStatus(title: "Desktop", value: codexAppOK ? "Found" : "Missing", tone: codexAppOK ? .green : .red),
                HealthStatus(title: "Accounts", value: codexRefresh.value, tone: codexRefresh.tone, detail: lastError, updatedAt: lastUpdatedAt),
                usageStatus
            ],
            claude: [
                HealthStatus(title: "Session", value: claudeSession.value, tone: claudeSession.tone,
                             detail: claude.lastError, updatedAt: claude.lastUpdatedAt),
                claudeUsageStatus
            ],
            cursor: cursor.state.isInstalled ? [HealthStatus(title: "Usage", value: "On Grok Build", tone: .neutral)] : [],
            notifications: HealthStatus(title: "Notifications", value: notificationHealthTitle, tone: notificationHealthTone)
        )
    }

    func positionAccountPanel() {
        guard let panel = accountPanel else { return }

        guard let button = statusItem.button,
              let window = button.window,
              let screen = window.screen ?? NSScreen.main else {
            positionAccountPanelAtScreenFallback(panel)
            return
        }

        let buttonFrameInWindow = button.convert(button.bounds, to: nil)
        let buttonFrame = window.convertToScreen(buttonFrameInWindow)
        let visibleFrame = screen.visibleFrame
        let margin: CGFloat = 8
        let panelSize = currentAccountPanelSize()

        var x = buttonFrame.midX - panelSize.width / 2
        x = max(visibleFrame.minX + margin, min(x, visibleFrame.maxX - panelSize.width - margin))

        var y = buttonFrame.minY - panelSize.height - margin
        if y < visibleFrame.minY + margin {
            y = min(buttonFrame.maxY + margin, visibleFrame.maxY - panelSize.height - margin)
        }

        panel.setFrame(NSRect(x: x, y: y, width: panelSize.width, height: panelSize.height), display: true)
    }

    func positionAccountPanelAtScreenFallback(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let visibleFrame = screen.visibleFrame
        let margin: CGFloat = 12
        let panelSize = currentAccountPanelSize()
        let x = visibleFrame.maxX - panelSize.width - margin
        let y = visibleFrame.maxY - panelSize.height - margin
        panel.setFrame(NSRect(x: x, y: y, width: panelSize.width, height: panelSize.height), display: true)
    }

    func closeAccountPanel() {
        clearArmedSwitch()
        accountPanel?.orderOut(nil)
        dismissSettingsPopover()
    }

    func refreshAccountPanelContentIfVisible() {
        guard accountPanel?.isVisible == true, !panelRefreshScheduled else { return }
        panelRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.panelRefreshScheduled = false
            guard self.accountPanel?.isVisible == true else { return }
            self.refreshAccountPanelContent()
        }
    }
}
