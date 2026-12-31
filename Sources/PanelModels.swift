import AppKit
import Foundation

struct AccountPanelState: Equatable {
    let accounts: [CodexAccount]
    let activeAccount: CodexAccount?
    let mode: AccountPanelMode
    let lastUpdatedText: String
    let lastError: String?
    let codexUsageError: String?
    var failedSavedQuotaEmails: Set<String> = []
    let isSwitching: Bool
    let isRedeemingReset: Bool
    let launchAtLoginEnabled: Bool
    let remindersEnabled: Bool
    let reminderThreshold: Int
    let confirmBeforeSwitching: Bool
    let armedSwitchEmail: String?
    let resetCreditsByEmail: [String: ResetCreditsSnapshot]
    let cachedResetBalancesByEmail: [String: CodexResetBalance]
    let health: PanelHealth
    let routeBProfiles: [RouteBProviderProfile]
    let selectedRouteBProfileID: String?
    let usageMode: UsageDisplayMode
    let claudeUsageMode: UsageDisplayMode
    let toolbarDisplayStyle: ToolbarDisplayStyle
    let activeRefreshInterval: Int
    let idleRefreshInterval: Int
    let accountLabels: [String: String]
    var codexAliases: [String: String] = [:]
    let claudeDisplayLabels: [String: String]
    let cursorDisplayLabel: String?
    let claude: ClaudePanelState
    let codexUsageByEmail: [String: DirectUsageSnapshot]
    let cursor: CursorUsageState
    var openCode = OpenCodeUsageState()
    var showsOpenCodeInMenuBar = false
    var antigravity = AntigravityUsageState()
    var antigravityDisplayLabels: [String: String] = [:]
    var menuBarAntigravityIDs: Set<String> = []
    var configFolderCounts: [ConfigFolders.Provider: Int] = [:]
    let menuBarCodexEmails: Set<String>
    let menuBarClaudeAccounts: Set<ClaudeUsageImport.Account>
    let menuBarPreview: [MenuBarGlyph.UsagePart]
    let analytics: AnalyticsPanelState
    let toastOnReset: Bool
    let confettiOnReset: Bool
    let reopenOnSameDesktop: Bool

    func label(for account: CodexAccount) -> String {
        accountLabels[account.email] ?? String(account.selector.prefix(1))
    }

    func label(for account: ClaudeAccountSummary) -> String {
        claudeDisplayLabels[account.id] ?? account.title
    }
}

struct PanelHealth: Equatable {
    let codex: [HealthStatus]
    let claude: [HealthStatus]
    let cursor: [HealthStatus]
    let notifications: HealthStatus
}

struct AccountPanelActions {
    let switchAccount: (String) -> Void
    let logoutAccount: (String, NSView) -> Void
    let refresh: () -> Void
    let editAccountLabel: (String, NSView) -> Void
    let editCursorLabel: (NSView) -> Void
    let setCodexInMenuBar: (String, Bool) -> Void
    let setOpenCodeInMenuBar: (Bool) -> Void
    let editAntigravityLabel: (String, NSView) -> Void
    let setAntigravityInMenuBar: (String, Bool) -> Void
    let showResetCredits: () -> Void
    let redeemResetCredit: (String, String) -> Void
    let selectRouteBProfile: (String) -> Void
    let settingsAction: (SettingsPanelAction, NSView?) -> Void
    let panelInteractionEnded: () -> Void
    let close: () -> Void
    let claude: ClaudePanelActions
    let analytics: AnalyticsPanelActions

    func performSettingsAction(_ action: SettingsPanelAction, from anchor: NSView? = nil) {
        settingsAction(action, anchor)
    }
}

struct ClaudePanelState: Equatable {
    let accounts: [ClaudeAccountSummary]
    let lastError: String?
    let updatedText: String
    let usageByAccount: [ClaudeUsageImport.Account: ClaudeUsageReading]
    let usageConnected: Bool
    let usageAvailable: Bool
    var pendingProfile: ClaudeUsageImport.Account? = nil
    var profileProgressText: String? = nil
    var isSigningIn = false
    var profiles: [ClaudeUsageImport.Account: ClaudeAccountSummary] = [:]
    var terminalProfileLinked = false
    var folders: [ClaudeFolderAccount] = []
    var menuBarFolderIDs: Set<String> = []

    var active: ClaudeAccountSummary? { accounts.first }
    var activeUsageAccount: ClaudeUsageImport.Account? {
        active.flatMap { ClaudeUsageImport.Account(subscription: $0.plan) }
    }
}

struct ClaudePanelActions {
    let signIn: (String?) -> Void
    let editAccountLabel: (String, NSView) -> Void
    let switchProfile: (ClaudeUsageImport.Account) -> Void
    let setInMenuBar: (ClaudeUsageImport.Account, Bool) -> Void
    let setFolderInMenuBar: (String, Bool) -> Void
}

struct AnalyticsPanelState: Equatable {
    let snapshot: AnalyticsSnapshot?
    let status: AnalyticsScanStatus
    let period: AnalyticsPeriod

    func model(actions: AnalyticsPanelActions) -> AnalyticsPanelModel {
        AnalyticsPanelModel(snapshot: snapshot, status: status, period: period,
                            selectPeriod: actions.selectPeriod, refresh: actions.refresh)
    }
}

struct AnalyticsPanelActions {
    let selectPeriod: (AnalyticsPeriod) -> Void
    let refresh: () -> Void
}
