import AppKit
import ApplicationServices
import Foundation
import Security
import UserNotifications

final class AccountFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var limitResetWatcher = LimitResetWatcher()
    // Helper invocations exit before configuring the menu bar.
    lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var accountPanel: NSPanel?
    var accountPanelMode: AccountPanelMode = .usage
    let timerTickInterval: TimeInterval = 5
    let fiveHourMenuBarMigrationDefaultsKey = "fiveHourMenuBarMigrationV1"
    let selectedRouteBProfileDefaultsKey = "selectedRouteBProfileID"
    let apiModeActiveDefaultsKey = "apiModeActive"
    let apiTokenUsageService = "com.mohamedfuad.codexaccountswitcher.openai"
    let apiCodexKeyAccount = "codex-api-key"
    let apiUsageKeyAccount = "usage-api-key"
    let launchAgentIdentifier = "com.mohamedfuad.codexaccountswitcher"
    let switchHistoryDefaultsKey = "switchHistoryV1"
    let resetHistoryDefaultsKey = "resetHistoryV1"
    let lastSwitchDateDefaultsKey = "lastSuccessfulSwitchDate"
    let resetCreditsRefreshInterval: TimeInterval = 300
    let directUsageRefreshInterval: TimeInterval = 30
    let savedQuotaRefreshInterval: TimeInterval = 900
    var lastSavedQuotaRefreshAt: Date?
    var refreshTimer: Timer?
    let preferences = AppPreferences()
    let commands = CodexCommands()
    var isResolvingCodexAuthPath = false
    var codexAuthResolveFinished = false
    var lastPanelState: AccountPanelState?
    var currentStatusTitleKey = ""
    var accounts: [CodexAccount] = []
    var lastError: String?
    var codexUsageError: String?
    var lastUpdatedAt: Date?
    var lastRefreshStartedAt: Date?
    var lastResetCreditsRefreshAt: Date?
    var lastDirectUsageRefreshAt: Date?
    var isRefreshing = false
    var isRefreshingResetCredits = false
    var pendingForceRefresh = false
    private var pendingSavedQuotaRefresh = false
    var failedSavedQuotaEmails = Set<String>()
    private var accountOperationGeneration = 0
    var isSwitching = false {
        didSet { if isSwitching && !oldValue { accountOperationGeneration += 1 } }
    }
    var isRedeemingReset = false {
        didSet { if isRedeemingReset && !oldValue { accountOperationGeneration += 1 } }
    }
    var resetStatusText: String?
    var directUsageSnapshotsByEmail: [String: DirectUsageSnapshot] = [:]
    let codexUsageCache = CodexUsageCache()
    let codexResetBalanceCache = CodexResetBalanceCache()
    var armedSwitchEmail: String?
    var armedSwitchClearWorkItem: DispatchWorkItem?
    var switchAnimationTimer: Timer?
    var switchAnimationFrame = 0
    var outsideClickMonitor: Any?
    var localClickMonitor: Any?
    var didResignActiveObserver: NSObjectProtocol?
    var suppressStatusToggleOpenUntil: Date?
    var panelRefreshScheduled = false
    var statusAnimationTitle: String?
    var statusAnimationGeneration = 0
    var notifiedLowUsageKeys = Set<String>()
    weak var accountLabelField: NSTextField?
    var settingsPopover: NSPopover?
    var notificationHealthTitle = "Checking"
    var notificationHealthTone = PanelTheme.Tone.orange
    var resetCreditsByEmail: [String: ResetCreditsSnapshot] = [:]
    lazy var codex = CodexClient(commands: commands)
    lazy var claude = ClaudeController(configurationDirectory: preferences.selectedClaudeDirectory)
    var claudeAvailableForUsage = false
    var claudeUsageConnected = false
    var claudeUsage: ClaudeUsageReading?
    var claudeSavedUsage: [ClaudeUsageImport.Account: ClaudeUsageReading] = [:]
    var isReadingClaudeUsage = false
    let claudeQuotaRefreshInterval: TimeInterval = 300
    var lastClaudeQuotaRefreshStartedAt: Date?
    var isRefreshingClaudeQuota = false
    var claudeQuotaRefreshError: String?
    var claudeUsageConfigurationRevision = 0
    var lastClaudeUsageIdentity: String?
    var didReadClaudeUsageIdentity = false
    var claudeUsageIdentityChangedAt: Date?
    var pendingClaudeProfile: ClaudeProfileRequest? {
        didSet {
            if oldValue?.id != pendingClaudeProfile?.id { updateStatusAnimationTimer() }
        }
    }
    var isCheckingClaudeProfile = false
    let cursor = CursorUsageController()
    let openCode = OpenCodeUsageController()
    let antigravity = AntigravityUsageController()
    var codexFolderReadings: [URL: CodexFolderReading] = [:]
    var claudeFolderReadings: [URL: ClaudeFolderAccount] = [:]
    var cursorTimer: Timer?
    let analytics = AnalyticsController()
    var analyticsTimer: Timer?
    var demoMode: Bool {
        ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_DEMO"] == "1"
    }
    var showPanelOnLaunch: Bool {
        ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_SHOW_PANEL"] == "1"
    }
    var showSettingsOnLaunch: Bool {
        ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_SHOW_SETTINGS"] == "1"
    }
    var showRouteBOnLaunch: Bool {
        ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_SHOW_ROUTE_B"] == "1"
    }
    var showResetsOnLaunch: Bool {
        ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_SHOW_RESETS"] == "1"
    }

    func removeLegacyApiModeDataIfNeeded() {
        let migrationKey = "legacyApiModeRemovedV3"
        guard !UserDefaults.standard.bool(forKey: migrationKey) else { return }
        UserDefaults.standard.set(false, forKey: apiModeActiveDefaultsKey)
        deleteKeychainSecret(account: apiCodexKeyAccount)
        deleteKeychainSecret(account: apiUsageKeyAccount)
        UserDefaults.standard.set(true, forKey: migrationKey)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if demoMode, let appearance = ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
        }
        if ProcessInfo.processInfo.arguments.contains("--restart-desktop") {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = self.restartCodexApp()
                FileHandle.standardOutput.write(Data((result.output + "\n").utf8))
                exit(result.status)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--install-lifecycle-monitor") {
            do {
                try installLaunchAgent()
            } catch {
                NSLog("AI Account Switcher lifecycle monitor install failed: \(error.localizedDescription)")
            }
            NSApp.terminate(nil)
            return
        }
        migrateMenuBarUsageModeToFiveHourIfNeeded()
        removeLegacyApiModeDataIfNeeded()
        upgradeClaudeTerminalProfileIfNeeded()
        _ = codex
        configureNotifications()
        configureStatusButton()
        claude.isEnabled = !demoMode
        claude.onChange = { [weak self] in
            guard let self else { return }
            if let account = self.activeClaudeQuotaAccount {
                self.preferences.rememberClaudeDirectory(self.currentClaudeDirectory, for: account, profile: self.claude.active)
            }
            self.refreshClaudeUsage()
            self.refreshUI()
        }
        claude.refresh()
        if !demoMode {
            refreshClaudeUsage()
            analytics.onChange = { [weak self] in self?.refreshAccountPanelContentIfVisible() }
            cursor.onChange = { [weak self] in self?.refreshUI() }
            cursor.refresh()
            openCode.onChange = { [weak self] in self?.refreshUI() }
            openCode.refresh()
            antigravity.onChange = { [weak self] in self?.refreshUI() }
            antigravity.refresh(folders: configFolders(.antigravity))
            cursorTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                self?.cursor.refresh()
                self?.openCode.refresh()
                self?.refreshAntigravity()
            }
            analytics.refresh()
            analyticsTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.analytics.refresh() }
        }
        refreshAccounts(force: true)
        if ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_CELEBRATE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                Celebration.celebrate([WatchedLimit(key: "demo", title: "Codex 5h", remaining: 100)], anchor: self?.statusItem.button?.window?.frame)
            }
        }
        if showPanelOnLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.showAccountPanel()
            }
            if showResetsOnLaunch {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    self?.showResetCreditsPanel()
                }
            } else if showRouteBOnLaunch {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    self?.showRouteBPanel()
                }
            } else if showSettingsOnLaunch {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    self?.showSettingsPanel()
                }
            }
        }
        let timer = Timer(timeInterval: timerTickInterval, repeats: true) { [weak self] _ in
            self?.refreshAccountsIfNeeded()
            self?.claude.refreshIfNeeded()
            self?.refreshClaudeUsage()
            self?.refreshClaudeQuotas()
        }
        timer.tolerance = 1
        RunLoop.current.add(timer, forMode: .common)
        refreshTimer = timer

        installPanelDismissHandlers()
    }

    func migrateMenuBarUsageModeToFiveHourIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: fiveHourMenuBarMigrationDefaultsKey) else { return }
        preferences.usageMode = .fiveHour
        UserDefaults.standard.set(true, forKey: fiveHourMenuBarMigrationDefaultsKey)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
        }
        if let didResignActiveObserver {
            NotificationCenter.default.removeObserver(didResignActiveObserver)
        }
    }

    func refreshAccountsIfNeeded() {
        let interval = codexIsFrontmost() ? preferences.activeRefreshInterval : preferences.idleRefreshInterval
        if let lastRefreshStartedAt,
           Date().timeIntervalSince(lastRefreshStartedAt) < TimeInterval(interval) {
            return
        }
        refreshAccounts(force: false)
    }

    func refreshAccounts(force: Bool = false, includeSavedQuota: Bool = false) {
        guard !isSwitching, !isRedeemingReset else { return }
        if demoMode {
            accounts = demoAccounts()
            resetCreditsByEmail = demoResetCreditsByEmail(for: accounts)
            lastError = nil
            lastUpdatedAt = Date()
            refreshUI()
            return
        }
        if includeSavedQuota { pendingSavedQuotaRefresh = true }
        guard !isRefreshing else {
            if force {
                pendingForceRefresh = true
                refreshUI()
            }
            return
        }
        if !force, let lastRefreshStartedAt {
            let interval = codexIsFrontmost() ? preferences.activeRefreshInterval : preferences.idleRefreshInterval
            if Date().timeIntervalSince(lastRefreshStartedAt) < TimeInterval(interval) {
                return
            }
        }
        isRefreshing = true
        // Inactive accounts are also read automatically, on a slower schedule than the active one.
        let refreshSaved = pendingSavedQuotaRefresh || RefreshPolicy.shouldRefresh(
            lastRefresh: lastSavedQuotaRefreshAt,
            ttl: savedQuotaRefreshInterval,
            force: false
        )
        pendingSavedQuotaRefresh = false
        if refreshSaved { lastSavedQuotaRefreshAt = Date() }
        let operationGeneration = accountOperationGeneration
        let folders = configFolders(.codex)
        lastRefreshStartedAt = Date()
        let shouldRefreshStatus = !isRefreshingResetCredits && RefreshPolicy.shouldRefresh(
            lastRefresh: lastDirectUsageRefreshAt,
            ttl: directUsageRefreshInterval,
            force: force
        )
        if shouldRefreshStatus { isRefreshingResetCredits = true }
        if force {
            refreshUI()
        }
        DispatchQueue.global(qos: .utility).async {
            let (completedResult, parsed) = self.commands.listCodexAccounts()
            Task {
                let refreshActive = completedResult.status == 0 && shouldRefreshStatus
                let limit = RefreshPolicy.savedQuotaLimit(refreshingActive: refreshActive)
                async let activeStatus = refreshActive
                    ? await self.codex.fetchStatus(for: parsed) : nil
                let folderResults = refreshSaved ? self.codex.folderUsage(folders, limit: limit) : [:]
                // A folder's own sign-in stays current; the saved export is only for accounts without one.
                let folderEmails = Set(folderResults.values.compactMap { result -> String? in
                    if case .success(let reading) = result, reading.usage != nil { return reading.email.lowercased() }
                    return nil
                })
                let saved = refreshSaved && completedResult.status == 0
                    ? self.codex.savedUsage(listing: completedResult.output, skipping: folderEmails, limit: limit, export: self.commands.exportLogins) : nil
                let status = await activeStatus
                await MainActor.run {
                    self.isRefreshing = false
                    if shouldRefreshStatus { self.isRefreshingResetCredits = false }
                    guard self.accountOperationGeneration == operationGeneration else {
                        if self.pendingForceRefresh && !self.isSwitching && !self.isRedeemingReset {
                            self.pendingForceRefresh = false
                            self.refreshAccounts(force: true)
                        }
                        return
                    }
                    var newAccounts: [CodexAccount]
                    let newError: String?
                    if completedResult.status == 0 {
                        newAccounts = parsed
                        newError = parsed.isEmpty ? "No codex-auth accounts found." : nil
                    } else {
                        newAccounts = []
                        newError = completedResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    let failedFolderEmails = self.storeCodexFolderResults(folderResults)
                    let folderReadings = folders.compactMap { folder in self.codexFolderReadings[folder].map { (folder: folder, reading: $0) } }
                    newAccounts += CodexFolderReading.unlisted(folderReadings, in: newAccounts)
                    let folderUsage = Dictionary(folderReadings.compactMap { entry in
                        folderEmails.contains(entry.reading.email.lowercased()) ? entry.reading.usage.map { (entry.reading.email.lowercased(), $0) } : nil
                    }, uniquingKeysWith: { first, _ in first })
                    let activeEmails = Set(newAccounts.filter(\.isActive).map(\.email))
                    if refreshSaved, completedResult.status == 0 || !folderResults.isEmpty {
                        self.failedSavedQuotaEmails = []
                        for account in newAccounts where !account.isActive {
                            if let usage = folderUsage[account.email.lowercased()] ?? saved?[account.email] {
                                self.codexUsageCache.recordVerified(usage, for: account)
                            } else if account.configFolder == nil || failedFolderEmails.contains(account.email.lowercased()) {
                                self.failedSavedQuotaEmails.insert(account.email)
                            }
                        }
                    } else {
                        self.failedSavedQuotaEmails.formIntersection(newAccounts.filter { !$0.isActive }.map(\.email))
                    }
                    let previousResetCredits = self.resetCreditsByEmail
                    let previousUsageError = self.codexUsageError
                    if let status {
                        self.directUsageSnapshotsByEmail = status.usage
                        if let active = newAccounts.first(where: \.isActive),
                           CodexAccount.verifiedActiveEmail(in: newAccounts) == active.email {
                            if let usage = status.usage[active.email] {
                                self.codexUsageCache.record(usage, for: active)
                            }
                            if let resets = status.resets[active.email] {
                                self.codexResetBalanceCache.record(resets, for: active)
                            }
                        }
                        self.resetCreditsByEmail = status.resets
                        self.codexUsageError = status.usageError
                        self.lastDirectUsageRefreshAt = Date()
                        self.lastResetCreditsRefreshAt = Date()
                    } else {
                        self.directUsageSnapshotsByEmail = self.directUsageSnapshotsByEmail.filter { activeEmails.contains($0.key) }
                        self.resetCreditsByEmail = self.resetCreditsByEmail.filter { activeEmails.contains($0.key) }
                        if activeEmails != Set(self.accounts.filter(\.isActive).map(\.email)) {
                            self.codexUsageError = nil
                        }
                    }
                    newAccounts = self.applyingDirectUsageSnapshots(to: newAccounts)

                    let stateChanged = newAccounts != self.accounts || newError != self.lastError
                        || self.resetCreditsByEmail != previousResetCredits || self.codexUsageError != previousUsageError
                    if completedResult.status == 0 {
                        self.lastUpdatedAt = Date()
                    }
                    if stateChanged || force || self.accountPanel?.isVisible == true {
                        self.accounts = newAccounts
                        self.lastError = newError
                        self.checkUsageReminder()
                        self.refreshUI()
                    }

                    if self.pendingForceRefresh {
                        self.pendingForceRefresh = false
                        self.refreshAccounts(force: true)
                    }
                }
            }
        }
    }

    /// Keeps the last reading of a folder that failed, and forgets one that signed out.
    private func storeCodexFolderResults(_ results: [URL: CodexFolderResult]) -> Set<String> {
        var failed = Set<String>()
        for (folder, result) in results {
            switch result {
            case .success(let reading):
                codexFolderReadings[folder] = reading
                if reading.usage == nil { failed.insert(reading.email.lowercased()) }
            case .signedOut: codexFolderReadings[folder] = nil
            case .failure: if let previous = codexFolderReadings[folder] { failed.insert(previous.email.lowercased()) }
            }
        }
        return failed
    }

    func refreshUI() {
        celebrateLimitResets()
        updateStatusTitle()
        if accountPanel?.isVisible == true {
            refreshAccountPanelContentIfVisible()
        } else {
            accountPanel = nil
            lastPanelState = nil
        }
    }

    func lastUpdatedText() -> String {
        if isRefreshing {
            return "refreshing..."
        }
        guard let lastUpdatedAt else {
            return "never"
        }
        let elapsed = max(0, Int(Date().timeIntervalSince(lastUpdatedAt)))
        if elapsed < 15 {
            return "just now"
        }
        if elapsed < 60 {
            return "\(elapsed)s ago"
        }
        let minutes = elapsed / 60
        if minutes < 10 {
            return "\(minutes)m ago"
        }
        if minutes < 60 {
            return "stale \(minutes)m"
        }
        return "stale \(minutes / 60)h"
    }

    @objc func refreshNow() {
        refreshAccounts(force: true, includeSavedQuota: accountPanelMode != .resets)
        claude.refresh()
        refreshClaudeUsage()
        if accountPanelMode != .resets { refreshClaudeQuotas(force: true) }
        if !demoMode {
            cursor.refresh()
            openCode.refresh()
            refreshAntigravity()
        }
    }

    var demoScenario: String? {
        guard demoMode else { return nil }
        return ProcessInfo.processInfo.environment["CODEX_ACCOUNT_SWITCHER_DEMO_SCENARIO"]
    }

    func deleteKeychainSecret(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: apiTokenUsageService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    func resolveCodexAuthPathInBackground() {
        guard !isResolvingCodexAuthPath else { return }
        isResolvingCodexAuthPath = true
        DispatchQueue.global(qos: .utility).async {
            _ = self.commands.codexAuthPath()
            DispatchQueue.main.async {
                self.isResolvingCodexAuthPath = false
                self.codexAuthResolveFinished = true
                self.refreshAccountPanelContentIfVisible()
            }
        }
    }

    func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.alertStyle = .warning
        _ = alert.runAbovePanel()
    }

}
