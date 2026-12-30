import AppKit
import Foundation

extension AccountSwitcherPanelView {

    func buildResetsBody(into body: NSView, theme: PanelTheme) -> CGFloat {
        var y: CGFloat = 0
        let summary = resetSummaryTile(theme: theme, y: y)
        body.addSubview(summary)
        y = summary.frame.maxY + 14

        if !state.accounts.isEmpty {
            body.place(makeLabel("Codex", size: 11, weight: .semibold, color: theme.secondaryText), x: inset + 4, y: y, width: 200)
            y += 20
            for account in orderedAccounts() where account.configFolder == nil {
                let group = resetAccountGroup(account, theme: theme, y: y)
                body.addSubview(group)
                y = group.frame.maxY + 10
            }
        }
        let claude = providerUsageRow(title: "Claude", buttonLabel: "Usage & Resets", action: .openClaudeUsage, theme: theme, y: y)
        body.addSubview(claude)
        return claude.frame.maxY + 8
    }

    private func resetSummaryTile(theme: PanelTheme, y: CGFloat) -> NSView {
        let summary = resetCreditsSummaryState()
        let expiries = state.activeAccount
            .flatMap { state.resetCreditsByEmail[$0.email] }
            .map { sortedAvailableResetCredits($0).map(\.expiresAt) } ?? []
        let days = expiries.compactMap { daysLeft(until: $0) }
        let urgent = days.filter { $0 <= 7 }.count
        let soon = days.filter { $0 > 7 && $0 <= 20 }.count
        let later = expiries.count - urgent - soon
        let hasBreakdown = !expiries.isEmpty

        let height: CGFloat = hasBreakdown ? 118 : 76
        let tile = TileView(frame: NSRect(x: inset, y: y, width: contentWidth, height: height), fill: theme.tileFill, border: theme.tileBorder)
        tile.place(makeLabel("Available resets", size: 11, color: theme.secondaryText), x: 14, y: 13, width: 160)

        let countText = summary.knownAccounts == 0 ? "—" : "\(summary.knownTotal)"
        let count = makeLabel(countText, size: 34, weight: .semibold, color: theme.primaryText, monospacedDigits: true, kern: -1)
        tile.place(count, x: 13, y: 28)
        let across = state.activeAccount == nil ? "No active Codex account"
            : (summary.hasError ? "Unavailable" : "Active Codex account")
        let acrossLabel = makeLabel(across, size: 12, color: theme.secondaryText)
        tile.place(acrossLabel, x: count.frame.maxX + 8, y: count.frame.maxY - acrossLabel.frame.height - 5, width: 170)

        if let next = expiries.compactMap({ $0 }).min(), let nextDays = daysLeft(until: next) {
            let tone = urgencyTone(days: nextDays)
            let dateText = DateFormatter.resetCreditShortDate.string(from: next)
            let capsule = CapsuleTagView(text: "\(dateText) · \(daysLeftText(nextDays))", theme: theme, foreground: theme.text(tone), background: theme.tint(tone), height: 20, fontSize: 11)
            tile.place(capsule, x: contentWidth - 14 - capsule.frame.width, y: 38)
            let caption = makeLabel("Next expiry", size: 11, color: theme.secondaryText, alignment: .right)
            tile.place(caption, x: contentWidth - 14 - 120, y: 13, width: 120)
        }

        if hasBreakdown {
            let bar = StackedBarView(frame: NSRect(x: 14, y: 78, width: contentWidth - 28, height: 6), segments: [
                (CGFloat(urgent), theme.color(.red)),
                (CGFloat(soon), theme.color(.orange)),
                (CGFloat(later), theme.color(.green))
            ])
            tile.addSubview(bar)
            var x: CGFloat = 14
            for (value, text, tone) in [(urgent, "within a week", PanelTheme.Tone.red), (soon, "within 20 days", .orange), (later, "later", .green)] where value > 0 {
                tile.addSubview(DotView(frame: NSRect(x: x, y: 96, width: 7, height: 7), color: theme.color(tone)))
                let legend = makeLabel("\(value) \(text)", size: 10.5, color: theme.secondaryText, monospacedDigits: true)
                tile.place(legend, x: x + 11, y: 92)
                x += 11 + legend.frame.width + 14
            }
        }
        return tile
    }

    private func resetAccountGroup(_ account: CodexAccount, theme: PanelTheme, y: CGFloat) -> NSView {
        let snapshot = account.isActive ? state.resetCreditsByEmail[account.email] : nil
        let cachedBalance = account.isActive ? nil : state.cachedResetBalancesByEmail[account.email]
        let needsLogin = account.isActive && (snapshot?.needsLogin == true || account.needsLogin)
        let credits = snapshot.map { sortedAvailableResetCredits($0) } ?? []
        let rowHeight: CGFloat = 40
        let cachedExpiries = cachedBalance?.expiries ?? []
        let bodyRows = needsLogin ? 1 : (account.isActive ? max(1, credits.count) : 1 + cachedExpiries.count)
        let canSwitch = !account.isActive && !account.needsLogin && !state.isSwitching && !state.isRedeemingReset
        let isArmed = canSwitch && state.confirmBeforeSwitching && state.armedSwitchEmail == account.email
        let switchAccount: () -> Void = { [weak self] in self?.actions.switchAccount(account.email) }
        let switchesOnPress = canSwitch && !isArmed
        let group = TileView(
            frame: NSRect(x: inset, y: y, width: contentWidth, height: rowHeight * CGFloat(1 + bodyRows)),
            fill: theme.tileFill, border: theme.tileBorder,
            hoverFill: switchesOnPress ? theme.tileHoverFill : nil,
            accessibilityLabel: switchesOnPress ? "Switch to \(account.email)" : nil,
            action: switchesOnPress ? switchAccount : nil
        )

        let tone: PanelTheme.Tone = account.isActive ? PanelTheme.usageTone(for: account.fiveHourRemaining) : .neutral
        group.addSubview(MonogramView(frame: NSRect(x: 12, y: 8, width: 24, height: 24), text: state.label(for: account), fill: account.isActive ? theme.tint(tone) : theme.controlFill, textColor: theme.text(tone)))
        let name = makeLabel(account.email, size: 12.5, weight: .semibold, color: theme.primaryText)
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = account.email
        var rowY = rowHeight
        group.addSubview(HairlineView(frame: NSRect(x: 12, y: rowY, width: contentWidth - 24, height: 0.5), color: theme.hairline))

        if needsLogin {
            group.place(name, x: 44, y: 12, width: contentWidth - 56)
            let signIn = GlassButton(title: "Sign In Again…", style: .secondary, theme: theme, height: 24, fontSize: 11.5,
                                     accessibilityLabel: "Sign in again to Codex for \(account.email)") { [weak self] in
                self?.actions.performSettingsAction(.addAccount)
            }
            signIn.isEnabled = !state.isSwitching && !state.isRedeemingReset
            signIn.toolTip = "Choose \(account.email) in your browser"
            let buttonX = contentWidth - 12 - signIn.frame.width
            group.place(signIn, x: buttonX, y: rowY + 8)
            group.place(makeLabel("Sign-in required", size: 11.5, color: theme.text(.orange)), x: 12, y: rowY + 12, width: buttonX - 24)
            return group
        }

        let countText: String
        if !account.isActive {
            countText = cachedBalance.map { String($0.count) } ?? "—"
        } else if let count = snapshot?.displayCount {
            countText = String(count)
        } else {
            countText = snapshot?.lastError != nil ? "Unavailable" : "Checking…"
        }
        let tag = CapsuleTagView(text: countText, theme: theme, foreground: theme.secondaryText, background: theme.controlFill)
        if !account.isActive {
            tag.setAccessibilityLabel(cachedBalance.map { "Last verified reset credit count: \($0.count)" } ?? "Reset credit count unknown")
        }
        group.place(tag, x: contentWidth - 12 - tag.frame.width, y: 11)
        group.place(name, x: 44, y: 12, width: contentWidth - 44 - tag.frame.width - 22)
        if !account.isActive {
            let detail = cachedBalance.map { "Last verified \(DateFormatter.resetCreditDisplay.string(from: $0.observedAt))" }
                ?? (account.needsLogin ? "Sign-in required" : "Switch to check resets")
            var rightEdge = contentWidth - 12
            if isArmed {
                for button in switchConfirmationButtons(theme: theme, confirm: switchAccount).reversed() {
                    rightEdge -= button.frame.width
                    group.place(button, x: rightEdge, y: rowY + 8)
                    rightEdge -= 6
                }
            }
            if switchesOnPress {
                group.setAccessibilityValue(cachedBalance.map { "\($0.count) reset credits. \(detail)" } ?? detail)
            }
            group.place(makeLabel(detail, size: 11.5, color: theme.secondaryText), x: 12, y: rowY + 12, width: rightEdge - 12)
            for expiry in cachedExpiries {
                rowY += rowHeight
                group.addSubview(HairlineView(frame: NSRect(x: 12, y: rowY, width: contentWidth - 24, height: 0.5), color: theme.hairline))
                placeExpiry(expiry, in: group, y: rowY, width: contentWidth - 24, theme: theme)
            }
            return group
        }
        if let error = snapshot?.lastError {
            let label = makeLabel("Couldn’t check · \(error)", size: 11.5, color: theme.text(.orange))
            label.toolTip = error
            group.place(label, x: 12, y: rowY + 12, width: contentWidth - 24)
            return group
        }
        guard let snapshot else {
            group.place(makeLabel("Checking reset credits…", size: 11.5, color: theme.secondaryText), x: 12, y: rowY + 12, width: contentWidth - 24)
            return group
        }
        guard !credits.isEmpty else {
            let text = (snapshot.displayCount ?? 0) > 0 ? "Credit details unavailable" : "No resets available"
            group.place(makeLabel(text, size: 11.5, color: theme.secondaryText), x: 12, y: rowY + 12, width: contentWidth - 24)
            return group
        }

        for (index, credit) in credits.enumerated() {
            if index > 0 {
                group.addSubview(HairlineView(frame: NSRect(x: 12, y: rowY, width: contentWidth - 24, height: 0.5), color: theme.hairline))
            }
            let use = GlassButton(title: "Use", style: .use, theme: theme, height: 24, fontSize: 11.5, accessibilityLabel: "Use reset expiring \(resetCreditExpiryText(credit))") { [weak self] in
                self?.actions.redeemResetCredit(account.email, credit.id)
            }
            use.toolTip = "Redeem this reset credit after confirmation"
            use.isEnabled = account.isActive && !state.isSwitching && !state.isRedeemingReset
            let useX = contentWidth - 12 - use.frame.width
            group.place(use, x: useX, y: rowY + 8)

            let date = placeExpiry(credit.expiresAt, in: group, y: rowY, width: useX - 96, theme: theme)
            date.toolTip = "Granted \(credit.grantedAt.map { DateFormatter.resetCreditDisplay.string(from: $0) } ?? "unknown")"
            rowY += rowHeight
        }
        return group
    }

    /// Draws the days-left capsule and expiry date of one credit row; returns the date label.
    @discardableResult
    private func placeExpiry(_ expiresAt: Date?, in group: NSView, y rowY: CGFloat, width: CGFloat, theme: PanelTheme) -> NSTextField {
        let days = daysLeft(until: expiresAt)
        let tone = days.map { urgencyTone(days: $0) } ?? .blue
        let due = CapsuleTagView(text: days.map { daysLeftText($0) } ?? "unknown", theme: theme, foreground: theme.text(tone), background: theme.tint(tone), height: 20, fontSize: 11, fixedWidth: 64)
        group.place(due, x: 12, y: rowY + 10)
        let text = expiresAt.map { DateFormatter.resetCreditDisplay.string(from: $0) } ?? "Unknown expiry"
        let date = makeLabel(text, size: 12, color: theme.primaryText, monospacedDigits: true)
        group.place(date, x: 86, y: rowY + 12, width: width)
        return date
    }

    func resetCreditsSubtitle() -> String {
        guard state.activeAccount != nil else { return "No active Codex account" }
        let summary = resetCreditsSummaryState()
        if summary.hasError { return "Codex reset credits unavailable" }
        return summary.knownAccounts == 0 ? "Checking Codex reset credits…" : "Reset credits for the active Codex account"
    }

    private func urgencyTone(days: Int) -> PanelTheme.Tone {
        if days <= 7 { return .red }
        if days <= 20 { return .orange }
        return .green
    }

    private func daysLeftText(_ days: Int) -> String {
        if days <= 0 { return "today" }
        return days == 1 ? "1 day" : "\(days) days"
    }

    private func resetCreditExpiryText(_ credit: ResetCredit) -> String {
        credit.expiresAt.map { DateFormatter.resetCreditDisplay.string(from: $0) } ?? "Unknown expiry"
    }

    private func daysLeft(until date: Date?) -> Int? {
        guard let date else { return nil }
        return max(0, Int(ceil(date.timeIntervalSince(Date()) / 86_400)))
    }

    private func sortedAvailableResetCredits(_ snapshot: ResetCreditsSnapshot) -> [ResetCredit] {
        snapshot.availableCredits.sorted { left, right in
            switch (left.expiresAt, right.expiresAt) {
            case let (left?, right?): return left < right
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
            }
        }
    }

    func resetCreditsSummaryState() -> (knownTotal: Int, knownAccounts: Int, hasError: Bool) {
        let snapshot = state.activeAccount.flatMap { state.resetCreditsByEmail[$0.email] }
        let count = snapshot?.displayCount
        return (count ?? 0, count == nil ? 0 : 1, snapshot?.lastError != nil)
    }

}
