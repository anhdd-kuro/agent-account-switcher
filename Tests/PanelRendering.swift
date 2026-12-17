import AppKit
import Foundation

@main
struct PanelRendering {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/account-switcher-panels", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let now = Date()
        var switched: String?
        var editedClaude: String?
        var switchedClaude: ClaudeUsageImport.Account?
        var editedCursor = false
        var settingsAction: SettingsPanelAction?
        var settingsAnchor: NSView?
        let actions = AccountPanelActions(
            switchAccount: { switched = $0 }, logoutAccount: { _, _ in }, refresh: {},
            editAccountLabel: { _, _ in }, editCursorLabel: { _ in editedCursor = true }, showResetCredits: {}, redeemResetCredit: { _, _ in },
            selectRouteBProfile: { _ in }, settingsAction: { settingsAction = $0; settingsAnchor = $1 },
            panelInteractionEnded: {}, close: {},
            claude: ClaudePanelActions(signIn: { _ in }, editAccountLabel: { id, _ in editedClaude = id }, switchProfile: { switchedClaude = $0 }),
            analytics: AnalyticsPanelActions(selectPeriod: { _ in }, refresh: {})
        )
        let cases: [(String, AccountPanelMode, String)] = [
            ("accounts", .usage, "standard"), ("accounts-connect", .usage, "needs-connect"),
            ("accounts-codex-cached", .usage, "codex-cached"),
            ("accounts-codex-failed", .usage, "codex-failed"),
            ("accounts-team-missing", .usage, "team-missing"),
            ("accounts-claude-both", .usage, "team-and-personal"),
            ("resets", .resets, "standard"), ("resets-cached", .resets, "resets-cached"),
            ("resets-confirm-switch", .resets, "armed"), ("resets-inactive-signed-out", .resets, "signed-out"),
            ("reset-sign-in", .resets, "reset-sign-in"), ("reset-sign-in-busy", .resets, "reset-sign-in-busy"),
            ("settings", .settings, "standard"), ("settings-health", .settings, "health-error"),
            ("settings-connect", .settings, "needs-connect"),
            ("settings-claude-accounts", .settings, "claude-accounts"),
            ("settings-claude-active", .settings, "claude-active"),
            ("route-b", .routeB, "standard"),
            ("analytics", .analytics, "standard"), ("empty", .usage, "empty"),
            ("signed-out", .usage, "signed-out"), ("confirm-switch", .usage, "armed"),
            ("overflow", .usage, "overflow"), ("analytics-loading", .analytics, "loading"),
            ("analytics-error", .analytics, "error")
        ]
        for (appearanceName, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            app.appearance = NSAppearance(named: appearance)
            for (name, mode, scenario) in cases {
                let state = makeState(mode: mode, scenario: scenario, now: now)
                precondition(state == makeState(mode: mode, scenario: scenario, now: now), "equal render inputs must be reusable")
                let view = AccountSwitcherPanelView(state: state, actions: actions)
                let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = app.appearance
                window.contentView = view
                view.layoutSubtreeIfNeeded()
                precondition(view.frame.width == 452 && view.frame.height <= AccountSwitcherPanelView.maximumPanelHeight())
                if name == "settings" || name == "settings-connect" {
                    let title = MenuBarGlyph.usageTitle(state.menuBarPreview, fontSize: 12.5, compact: false, lowColor: .labelColor)
                    var pictures = 0
                    title.enumerateAttribute(.attachment, in: NSRange(location: 0, length: title.length)) { attachment, _, _ in
                        if attachment is NSTextAttachment { pictures += 1 }
                    }
                    precondition(pictures == 3, "Two provider icons and the stacked Codex quota must render")
                    precondition(!title.string.contains("Claude") && !title.string.contains("Cursor"))
                    precondition(title.string.contains("72%") == (name == "settings"))
                }
                if name == "settings-claude-accounts" || name == "settings-claude-active" {
                    let showsTeam = name == "settings-claude-accounts"
                    let title = MenuBarGlyph.usageTitle(state.menuBarPreview, fontSize: 12.5, compact: false, lowColor: .labelColor)
                    precondition(title.string.contains("72% · 1h") && title.string.contains("35% · 3h") == showsTeam)
                    for provider in ["logo-openai", "logo-claude"] {
                        var switching = state.menuBarPreview
                        switching[switching.firstIndex { $0.logo == provider }!].spinnerFrame = 2
                        let animated = MenuBarGlyph.usageTitle(switching, fontSize: 12.5, compact: false, lowColor: .labelColor)
                        precondition(animated.string == title.string && animated.size().width == title.size().width,
                                     "a provider spinner preserves the menu text and width")
                    }
                    let elements = descendants(view)
                    let usage = elements.compactMap { $0 as? TileView }.first { $0.accessibilityLabel() == "Usage & Resets" }
                    precondition(usage?.accessibilityPerformPress() == true)
                    precondition(settingsAction == .claudeQuotaSettings && settingsAnchor === usage?.superview)
                    precondition(!elements.compactMap { $0 as? ToggleSwitch }.contains { $0.accessibilityLabel()?.hasPrefix("Show Claude") == true })
                    settingsAnchor = nil
                }
                if name == "accounts" {
                    let account = descendants(view).compactMap { $0 as? TileView }.first { $0.accessibilityLabel() == "Switch to backup@example.com" }
                    precondition(account?.accessibilityPerformPress() == true)
                    precondition(switched == "backup@example.com", "account action must carry its email query")
                }
                if name == "confirm-switch" {
                    let confirm = descendants(view).compactMap { $0 as? NSButton }.first { $0.attributedTitle.string == "Confirm" }
                    precondition(confirm != nil)
                    confirm?.performClick(nil)
                    precondition(switched == "backup@example.com")
                }
                if name == "resets" || name == "resets-cached" {
                    let elements = descendants(view)
                    let buttons = elements.compactMap { $0 as? NSButton }
                    precondition(buttons.filter { $0.attributedTitle.string == "Use" }.count == 1)
                    precondition(!buttons.contains { $0.attributedTitle.string == "Switch" })
                    let inactive = elements.compactMap { $0 as? TileView }.first { $0.accessibilityLabel() == "Switch to backup@example.com" }
                    switched = nil
                    precondition(inactive?.accessibilityPerformPress() == true)
                    precondition(switched == "backup@example.com", "inactive reset tile uses the existing account switch action")
                    precondition(!elements.compactMap { $0 as? TileView }.contains { $0.accessibilityLabel() == "Switch to active@example.com" })
                    let labels = elements.compactMap { ($0 as? NSTextField)?.stringValue }
                    precondition(labels.contains("active@example.com") && labels.contains("backup@example.com"))
                    let tags = elements.compactMap { ($0 as? CapsuleTagView)?.accessibilityLabel() }
                    if name == "resets-cached" {
                        precondition(tags.contains("Last verified reset credit count: 4"))
                        precondition(labels.contains { $0.hasPrefix("Last verified ") })
                    } else {
                        precondition(tags.contains("Reset credit count unknown"))
                        precondition(labels.contains("Switch to check resets"))
                    }
                    settingsAction = nil
                    buttons.first { $0.attributedTitle.string == "Usage & Resets" }?.performClick(nil)
                    precondition(settingsAction == .openClaudeUsage)
                }
                if name == "resets-confirm-switch" || name == "resets-inactive-signed-out" || name == "reset-sign-in-busy" {
                    let elements = descendants(view)
                    precondition(!elements.compactMap { $0 as? TileView }.contains { $0.accessibilityLabel() == "Switch to backup@example.com" })
                    if name == "resets-confirm-switch" {
                        let buttons = elements.compactMap { $0 as? NSButton }
                        let confirm = buttons.first { $0.attributedTitle.string == "Confirm" }
                        let cancel = buttons.first { $0.attributedTitle.string == "Cancel" }
                        precondition(confirm != nil && cancel != nil)
                        switched = nil
                        confirm?.performClick(nil)
                        precondition(switched == "backup@example.com")
                        settingsAction = nil
                        cancel?.performClick(nil)
                        precondition(settingsAction == .cancelSwitchConfirmation)
                    }
                }
                if name == "signed-out" {
                    let signIn = descendants(view).compactMap { $0 as? NSButton }.first { $0.attributedTitle.string == "Sign In…" }
                    precondition(signIn != nil)
                    signIn?.performClick(nil)
                    precondition(settingsAction == .addAccount)
                }
                if name.hasPrefix("reset-sign-in") {
                    let buttons = descendants(view).compactMap { $0 as? NSButton }.filter { $0.attributedTitle.string == "Sign In Again…" }
                    precondition(buttons.count == 1, "only the expired account needs to sign in again")
                    let button = buttons[0]
                    precondition(button.accessibilityLabel() == "Sign in again to Codex for active@example.com")
                    precondition(button.isEnabled == (name == "reset-sign-in"))
                    if button.isEnabled {
                        settingsAction = nil
                        button.performClick(nil)
                        precondition(settingsAction == .addAccount, "re-login uses the existing browser flow")
                    }
                }
                if name == "settings-health" {
                    let elements = descendants(view)
                    let labels = elements.compactMap { $0 as? NSTextField }
                    let expected = ["Codex codex-auth, OK", "Claude Session, Signed out", "Claude Usage, On Claude", "Cursor Usage, On Cursor", "App Notifications, Allowed"]
                    for label in expected {
                        precondition(labels.contains { $0.isAccessibilityElement() && $0.accessibilityLabel() == label }, "Missing health check \(label)")
                    }
                    let statusHeader = labels.first { $0.stringValue == "Status" }!
                    let timeHeader = labels.first { $0.stringValue == "Last updated" }!
                    precondition(statusHeader.frame.maxX < timeHeader.frame.minX)
                    let time = now.formatted(date: .numeric, time: .shortened)
                    let value = labels.first { $0.accessibilityLabel() == "Codex Accounts, Ready, last updated \(time)" }!
                    let timestamp = labels.first { $0.superview === value.superview && $0.stringValue == time }!
                    precondition(timestamp.frame.minX == timeHeader.frame.minX && timestamp.frame.minY == value.frame.minY)
                    if let scroll = elements.compactMap({ $0 as? NSScrollView }).first, let document = scroll.documentView {
                        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.frame.height - scroll.contentView.bounds.height)))
                        scroll.reflectScrolledClipView(scroll.contentView)
                    }
                }
                if name == "settings-connect" || name == "accounts-connect" {
                    let button = descendants(view).compactMap { $0 as? GlassButton }.first {
                        $0.accessibilityLabel() == "Local usage" || $0.attributedTitle.string == "Connect Usage…"
                    }
                    settingsAction = nil
                    precondition(button != nil && button?.image == nil)
                    button?.performClick(nil)
                    precondition(settingsAction == .connectClaudeUsage && settingsAnchor === button)
                    settingsAnchor = nil
                }
                if name == "accounts" || name.hasPrefix("accounts-codex-") {
                    let backup = descendants(view).compactMap { $0 as? TileView }.first {
                        $0.accessibilityLabel() == "Switch to backup@example.com"
                    }!
                    let rows = descendants(backup)
                    if name.hasPrefix("accounts-codex-") {
                        if name == "accounts-codex-failed" {
                            precondition(rows.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("Refresh failed") })
                        }
                        let bars = rows.compactMap { $0 as? UsageBarRowView }
                        precondition(bars.count == 1 && bars[0].accessibilityLabel()?.hasPrefix("7d 52% left") == true)
                    } else {
                        precondition(rows.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Refresh to check quota" })
                    }
                }
                if name == "accounts-claude-both" {
                    let elements = descendants(view)
                    let headings = elements.compactMap { $0 as? NSTextField }
                    let active = headings.first { $0.stringValue == "Team · team@example.com" }!
                    let personal = headings.first { $0.stringValue == "Personal" }!
                    precondition(headings.contains { $0.stringValue == "Max · personal@example.com" })
                    precondition(!headings.contains { $0.stringValue == "Claude Code quota" })
                    let windows = elements.compactMap { $0 as? UsageBarRowView }
                    let teamFiveHour = windows.first { $0.accessibilityLabel()?.hasPrefix("5h 97% left") == true }!
                    let teamWeekly = windows.first { $0.accessibilityLabel()?.hasPrefix("7d 4% left") == true }!
                    let personalWeekly = windows.first { $0.accessibilityLabel()?.hasPrefix("7d 56% left") == true }!
                    precondition(active.frame.maxY <= teamFiveHour.frame.minY && teamWeekly.superview !== personal.superview)
                    precondition(personal.frame.maxY <= personalWeekly.frame.minY)
                    let profileRows = elements.compactMap { $0 as? TileView }
                    let row = profileRows.first { $0.accessibilityLabel() == "Switch to Claude Personal" }
                    switchedClaude = nil
                    precondition(row?.accessibilityPerformPress() == true && switchedClaude == .personal)
                    precondition(!profileRows.contains { $0.accessibilityLabel() == "Switch to Claude Team" })
                    precondition(!elements.compactMap { $0 as? GlassButton }.contains { $0.attributedTitle.string == "Switch" })
                }
                if name == "settings" {
                    let buttons = descendants(view).compactMap { $0 as? NSButton }
                    let disconnect = buttons.first { $0.attributedTitle.string == "Disconnect…" }
                    disconnect?.performClick(nil)
                    precondition(disconnect != nil && settingsAction == .disconnectClaudeUsage && settingsAnchor === disconnect)
                    editedClaude = nil
                    editedCursor = false
                    buttons.first { $0.accessibilityLabel() == "Rename Claude account" }?.performClick(nil)
                    buttons.first { $0.accessibilityLabel() == "Rename Cursor display label" }?.performClick(nil)
                    precondition(editedClaude == "demo-personal" && editedCursor)
                    let reminder = buttons.first { $0 is GlassButton && $0.accessibilityLabel() == "Edit Usage reminder" }!
                    precondition(reminder.image == nil, "Settings popover triggers have no selector arrow")
                    reminder.performClick(nil)
                    precondition(settingsAction == .editUsageReminder && settingsAnchor === reminder)
                    let tiles = descendants(view).compactMap { $0 as? TileView }
                    for (label, action) in [("Usage & Resets", SettingsPanelAction.claudeQuotaSettings),
                                            ("Usage Dashboard", .openCursorUsage), ("Import Usage CSV…", .importCursorUsage)] {
                        settingsAction = nil
                        precondition(tiles.first { $0.accessibilityLabel() == label }?.accessibilityPerformPress() == true)
                        precondition(settingsAction == action)
                    }
                    settingsAnchor = nil
                }
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Cannot allocate panel image") }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Cannot encode panel image") }
                try png.write(to: output.appendingPathComponent("\(name)-\(appearanceName).png"))
                let geometry = descendants(view).map { child -> [String: Any] in
                    var result: [String: Any] = ["type": String(describing: type(of: child)), "frame": NSStringFromRect(child.frame)]
                    if let label = child as? NSTextField { result["text"] = label.stringValue }
                    if let button = child as? NSButton { result["title"] = button.attributedTitle.string }
                    return result
                }
                try JSONSerialization.data(withJSONObject: geometry, options: [.prettyPrinted, .sortedKeys])
                    .write(to: output.appendingPathComponent("\(name)-\(appearanceName).json"))
                window.contentView = nil
            }
        }
        let standard = makeState(mode: .usage, scenario: "standard", now: now)
        precondition(standard != makeState(mode: .usage, scenario: "new-reset-date", now: now), "changed reset countdown inputs must rebuild the panel")
        print("Rendered \(cases.count * 2) synthetic panels and verified account, confirmation, sign-in, sizing and render-state behavior: \(output.path)")
    }

    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    static func makeState(mode: AccountPanelMode, scenario: String, now: Date) -> AccountPanelState {
        let signedOut = scenario == "signed-out"
        let healthError = scenario == "health-error"
        var codex = [
            CodexAccount(selector: "1", email: "active@example.com", plan: "business", fiveHourUsage: "81% (18:00)", weeklyUsage: "64% (Mon 18:00)", fiveHourRemaining: 81, weeklyRemaining: 64, lastActivity: "Now", isActive: true),
            CodexAccount(selector: "2", email: "backup@example.com", plan: "plus", fiveHourUsage: signedOut ? "Login expired" : "-", weeklyUsage: "-", fiveHourRemaining: nil, weeklyRemaining: nil, lastActivity: "Yesterday", isActive: false)
        ]
        if scenario == "empty" { codex = [] }
        if scenario == "overflow" {
            codex += (3...18).map { i in
                CodexAccount(selector: "\(i)", email: "account-\(i)@example.com", plan: "plus", fiveHourUsage: "-", weeklyUsage: "-", fiveHourRemaining: nil, weeklyRemaining: nil, lastActivity: "Yesterday", isActive: false)
            }
        }
        let teamMissing = scenario == "team-missing"
        let bothClaudeAccounts = scenario == "team-and-personal"
        let teamActive = teamMissing || bothClaudeAccounts
        let claude = scenario == "empty" || healthError ? [] : [teamActive
            ? ClaudeAccountSummary(id: "demo-team", title: "Team", email: "team@example.com", plan: "Claude Team")
            : ClaudeAccountSummary(id: "demo-personal", title: "Personal", email: "personal@example.com", plan: "Claude Pro")]
        let credit = ResetCredit(id: "demo-credit", title: "Reset", resetType: "full", status: "available", grantedAt: now.addingTimeInterval(-86400), expiresAt: now.addingTimeInterval(6 * 86400))
        let resetCredits: [String: ResetCreditsSnapshot] = scenario.hasPrefix("reset-sign-in") ? [
            "active@example.com": .loginRequired
        ] : [
            "active@example.com": ResetCreditsSnapshot(availableCount: 1, credits: [credit], lastUpdatedText: "just now", lastError: nil)
        ]
        let usage = DirectUsageSnapshot(fiveHour: UsageLimitWindowSnapshot(remainingPercent: 81, resetAt: now.addingTimeInterval(scenario == "new-reset-date" ? 14400 : 7200)), weekly: UsageLimitWindowSnapshot(remainingPercent: 64, resetAt: now.addingTimeInterval(3 * 86400)))
        var codexUsageByEmail = ["active@example.com": usage]
        if scenario == "codex-cached" || scenario == "codex-failed" {
            codexUsageByEmail["backup@example.com"] = .init(
                fiveHour: .init(remainingPercent: 0, resetAt: nil),
                weekly: .init(remainingPercent: 52, resetAt: now.addingTimeInterval(86400)),
                fiveHourReported: false
            )
        }
        let claudeUsage: ClaudeUsageReading? = claude.isEmpty || scenario == "needs-connect" || teamMissing ? nil : .init(
            fiveHour: .init(remainingPercent: teamActive ? 97 : 72, resetAt: now.addingTimeInterval(3600)),
            weekly: .init(remainingPercent: teamActive ? 4 : 43, resetAt: now.addingTimeInterval(172800)), observedAt: now
        )
        var usageByAccount: [ClaudeUsageImport.Account: ClaudeUsageReading] = [:]
        usageByAccount[teamActive ? .team : .personal] = claudeUsage
        if bothClaudeAccounts {
            usageByAccount[.personal] = .init(fiveHour: nil, weekly: .init(remainingPercent: 56, resetAt: now.addingTimeInterval(86400)), observedAt: now)
        }
        var preview: [MenuBarGlyph.UsagePart] = [
            .init(logo: "logo-openai", text: "81% 64%", isLow: false, lines: [["5h", "81%", "2h"], ["7d", "64%", "3d"]]),
            .init(logo: "logo-claude", text: claudeUsage == nil ? "" : "72%", isLow: false,
                  reset: claudeUsage == nil ? nil : "1h")
        ]
        let showsTeam = scenario == "claude-accounts"
        if showsTeam {
            preview.append(.init(logo: "logo-claude", text: "35%", isLow: false, reset: "3h"))
        }
        return AccountPanelState(
            accounts: codex, activeAccount: codex.first, mode: mode, lastUpdatedText: "just now", lastError: nil, codexUsageError: nil, failedSavedQuotaEmails: scenario == "codex-failed" ? ["backup@example.com"] : [],
            isSwitching: false, isRedeemingReset: scenario == "reset-sign-in-busy",
            launchAtLoginEnabled: false, remindersEnabled: true, reminderThreshold: 10,
            confirmBeforeSwitching: scenario == "armed",
            armedSwitchEmail: scenario == "armed" ? "backup@example.com" : nil,
            resetCreditsByEmail: resetCredits,
            cachedResetBalancesByEmail: scenario == "resets-cached" ? [
                "backup@example.com": .init(count: 4, observedAt: now.addingTimeInterval(-300), validUntil: now.addingTimeInterval(3600))
            ] : [:],
            health: PanelHealth(
                codex: [
                    HealthStatus(title: "codex-auth", value: "OK", tone: .green),
                    HealthStatus(title: "Desktop", value: "Found", tone: .green),
                    HealthStatus(title: "Accounts", value: "Ready", tone: .green, updatedAt: now),
                    HealthStatus(title: "Usage", value: healthError ? "Unavailable" : "Ready", tone: healthError ? .orange : .green, updatedAt: healthError ? nil : now)
                ],
                claude: [
                    HealthStatus(title: "Session", value: healthError ? "Signed out" : "OK", tone: healthError ? .red : .green),
                    HealthStatus(title: "Usage", value: "On Claude", tone: .neutral)
                ],
                cursor: scenario == "empty" ? [] : [HealthStatus(title: "Usage", value: "On Cursor", tone: .neutral)],
                notifications: HealthStatus(title: "Notifications", value: "Allowed", tone: .green)
            ),
            routeBProfiles: routeBProviderProfiles, selectedRouteBProfileID: nil,
            usageMode: .both, claudeUsageMode: .fiveHour, toolbarDisplayStyle: .detailed,
            activeRefreshInterval: 5, idleRefreshInterval: 30, accountLabels: ["active@example.com": "A", "backup@example.com": "B"],
            claudeDisplayLabels: ["demo-personal": "Personal Claude"], cursorDisplayLabel: "Work Cursor",
            claude: ClaudePanelState(accounts: claude, lastError: nil, updatedText: "just now",
                                     usageByAccount: usageByAccount, usageConnected: claudeUsage != nil || teamMissing, usageAvailable: true,
                                     profiles: bothClaudeAccounts ? [.personal: .init(id: "demo-personal-profile", title: "Personal", email: "personal@example.com", plan: "Claude Max")] : [:]),
            codexUsageByEmail: codexUsageByEmail,
            cursor: CursorUsageState(isInstalled: scenario != "empty"),
            menuBarPreview: preview,
            analytics: AnalyticsPanelState(snapshot: scenario == "loading" ? nil : analytics(now: now), status: AnalyticsScanStatus(isScanning: scenario == "loading", processedBytes: 1024, totalBytes: 4096, lastError: scenario == "error" ? "Synthetic read error" : nil), period: .month),
            toastOnReset: true, confettiOnReset: true, reopenOnSameDesktop: true
        )
    }

    private static func analytics(now: Date) -> AnalyticsSnapshot {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let totals = AnalyticsTotals(input: 1000, cached: 500, cacheCreation: 0, output: 300, reasoning: 0, total: 1800, conversations: 2, costUSD: 0.12)
        let model = AnalyticsModelShare(name: "example-model", tokens: 1800, share: 100)
        let heat = (0..<182).map { i in AnalyticsHeatCell(day: cal.date(byAdding: .day, value: i - 181, to: today)!, tokens: i % 5 == 0 ? 0 : 1800, level: i % 5) }
        return AnalyticsSnapshot(period: .month, from: today, to: today, totals: totals, costIsPartial: false,
            sources: [AnalyticsSourceShare(source: .codex, tokens: 1800, share: 100, modelCount: 1)], topModels: [model],
            last7dTokens: 1800, last30dTokens: 1800, averageDailyTokens: 1800, started: heat.first?.day, activeDays: 30,
            heatmap: heat, trend: [AnalyticsTrendBar(start: today, segments: [model], isFuture: false)],
            daily: [AnalyticsDay(day: today, totals: totals, modelTokens: ["example-model": 1800])],
            projects: [AnalyticsProject(name: "example/project", totals: totals)], scannedAt: now)
    }
}
