import AppKit
import Foundation

extension AppDelegate {
    func showResetCreditsPanel() {
        accountPanelMode = .resets
        refreshAccountPanelContentIfVisible()
        refreshResetCreditsIfNeeded(force: false)
        claude.refreshIfNeeded(maximumAge: 60)
    }

    func refreshResetCreditsIfNeeded(force: Bool) {
        guard !demoMode, !isSwitching, !isRedeemingReset, !isRefreshingResetCredits else { return }
        guard RefreshPolicy.shouldRefresh(
            lastRefresh: lastResetCreditsRefreshAt,
            ttl: resetCreditsRefreshInterval,
            force: force
        ) else { return }
        refreshAccounts(force: true)
    }

    func redeemResetCreditFromPanel(email: String, creditID: String) {
        guard
            CodexAccount.verifiedActiveEmail(in: accounts) == email,
            let account = accounts.first(where: { $0.email == email && $0.isActive }),
            let credit = resetCreditsByEmail[email]?.availableCredits.first(where: { $0.id == creditID })
        else {
            showAlert(title: "Reset unavailable", message: "The selected reset credit could not be found. Refresh the switcher and try again.")
            return
        }

        confirmAndRedeemResetCredit(account: account, credit: credit)
    }

    func confirmAndRedeemResetCredit(account: CodexAccount, credit: ResetCredit) {
        guard !isRedeemingReset else {
            showAlert(title: "Reset already running", message: "Wait for the current reset verification to finish before using another credit.")
            return
        }
        let expires = credit.expiresAt.map { DateFormatter.resetCreditDisplay.string(from: $0) } ?? "unknown expiry"
        let alert = NSAlert()
        alert.messageText = "Redeem reset for \(toolbarLabel(for: account))?"
        alert.informativeText = "This will spend one Codex reset credit for \(preferences.compactEmail(account.email)) and refresh the account's rate-limit window.\n\nExpires: \(expires)"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Redeem Reset")
        alert.addButton(withTitle: "Cancel")

        // The account panel deliberately sits at status-bar level, above a normal
        // modal alert. Hide it before presenting the spending confirmation so the
        // confirmation cannot be obscured underneath the menu-bar panel.
        closeAccountPanel()
        alert.window.center()
        guard alert.runAbovePanel() == .alertFirstButtonReturn else { return }

        redeemResetCredit(account: account, credit: credit)
    }

    func redeemResetCredit(account: CodexAccount, credit: ResetCredit) {
        guard !demoMode, !isSwitching, !isRedeemingReset,
              CodexAccount.verifiedActiveEmail(in: accounts) == account.email else { return }

        closeAccountPanel()
        let label = toolbarLabel(for: account)
        let displayedCreditCount = resetCreditsByEmail[account.email]?.displayCount
        isRedeemingReset = true
        codexResetBalanceCache.invalidate(for: account)
        beginStatusAnimation(title: "Resetting")

        Task {
            let result = await self.codex.consumeResetCredit(email: account.email, creditID: credit.id)
            switch result {
            case .failure(let message):
                await MainActor.run {
                    self.isRedeemingReset = false
                    self.endStatusAnimation()
                    self.setResetStatus("\(label) · reset failed")
                    self.recordReset(
                        label: label,
                        result: "failed",
                        creditBefore: displayedCreditCount,
                        creditAfter: nil,
                        usage: nil,
                        detail: message
                    )
                    self.showAlert(title: "Reset failed", message: message)
                    self.setResetStatus(nil)
                    self.refreshAccounts(force: true)
                }

            case .success(let receipt), .unconfirmed(let receipt):
                let accepted: Bool
                if case .success = result { accepted = true } else { accepted = false }
                let creditBefore = receipt.creditCountBefore ?? displayedCreditCount
                await MainActor.run {
                    _ = self.beginStatusAnimation(title: "Verifying")
                }

                let verification = await self.verifyResetRedemption(
                    email: account.email,
                    receipt: receipt
                )

                await MainActor.run {
                    if let resetSnapshot = verification.resetSnapshot,
                       CodexAccount.verifiedActiveEmail(in: self.accounts) == account.email {
                        self.resetCreditsByEmail[account.email] = resetSnapshot
                        self.lastResetCreditsRefreshAt = Date()
                        if verification.creditConfirmed {
                            self.codexResetBalanceCache.record(resetSnapshot, for: account)
                        }
                    }
                    if let usageSnapshot = verification.usageSnapshot,
                       CodexAccount.verifiedActiveEmail(in: self.accounts) == account.email {
                        self.applyDirectUsage(usageSnapshot, toEmail: account.email)
                        self.lastUpdatedAt = Date()
                        self.lastError = nil
                    }
                    self.isRedeemingReset = false

                    let creditAfter = verification.resetSnapshot?.displayCount
                    let confirmed = verification.creditConfirmed && verification.usageConfirmed
                    let resultName = confirmed ? "confirmed" : "pending"
                    self.endStatusAnimation()
                    self.setResetStatus(confirmed ? "\(label) · reset ✓" : "\(label) · pending")
                    self.recordReset(
                        label: label,
                        result: resultName,
                        creditBefore: creditBefore,
                        creditAfter: creditAfter,
                        usage: verification.usageSnapshot,
                        detail: accepted || confirmed ? verification.detail : "Spend outcome uncertain. \(verification.detail)"
                    )
                    self.refreshUI()

                    if confirmed {
                        self.showAlert(
                            title: "Reset confirmed",
                            message: self.resetConfirmationMessage(
                                label: label,
                                creditBefore: creditBefore,
                                creditAfter: creditAfter,
                                usage: verification.usageSnapshot,
                                attempts: verification.attempts
                            )
                        )
                    } else {
                        self.showAlert(
                            title: accepted ? "Reset accepted" : "Reset outcome pending",
                            message: self.resetPendingMessage(
                                label: label,
                                accepted: accepted,
                                creditBefore: creditBefore,
                                creditAfter: creditAfter,
                                usage: verification.usageSnapshot,
                                detail: verification.detail
                            )
                        )
                    }

                    self.setResetStatus(nil)
                    self.refreshUI()
                    self.refreshAccounts(force: true)
                }
            }
        }
    }

    func verifyResetRedemption(email: String, receipt: ResetConsumeReceipt) async -> ResetVerificationOutcome {
        let delays: [TimeInterval] = [0, 0.8, 1.5, 3]
        var latestReset: ResetCreditsSnapshot?
        var latestUsage: DirectUsageSnapshot?
        var confirmation = ResetConfirmation(currentCreditCount: nil, receipt: receipt, usage: nil)
        var attempts = 0

        for delay in delays {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            let status = await codex.fetchVerifiedStatus(email: email)
            attempts += 1
            if case .success(let snapshot) = status.resets {
                latestReset = snapshot
            }
            if case .success(let snapshot) = status.usage {
                latestUsage = snapshot
            }
            confirmation = ResetConfirmation(currentCreditCount: latestReset?.displayCount, receipt: receipt, usage: latestUsage)
            if confirmation.creditConfirmed && confirmation.usageConfirmed { break }
            // App Server errors already have their own bounded timeout. Wait for
            // the normal refresh when a read fails or the account changes.
            guard case .success = status.usage, case .success = status.resets else { break }
        }

        let detail = [
            confirmation.creditConfirmed ? "credit confirmed" : "credit verification pending",
            confirmation.usageConfirmed ? "usage confirmed" : "usage verification pending"
        ].joined(separator: ", ")
        return ResetVerificationOutcome(
            resetSnapshot: latestReset,
            usageSnapshot: latestUsage,
            creditConfirmed: confirmation.creditConfirmed,
            usageConfirmed: confirmation.usageConfirmed,
            attempts: attempts,
            detail: detail
        )
    }

    func applyDirectUsage(_ usage: DirectUsageSnapshot, toEmail email: String) {
        directUsageSnapshotsByEmail[email] = usage
        if let active = accounts.first(where: { $0.isActive && $0.email == email }) {
            codexUsageCache.record(usage, for: active)
        }
        accounts = applyingDirectUsageSnapshots(to: accounts)
    }

    func applyingDirectUsageSnapshots(to source: [CodexAccount]) -> [CodexAccount] {
        source.map { account in
            guard account.isActive, let usage = directUsageSnapshotsByEmail[account.email] else { return account }
            return account.applying(usage)
        }
    }

    func resetConfirmationMessage(
        label: String,
        creditBefore: Int?,
        creditAfter: Int?,
        usage: DirectUsageSnapshot?,
        attempts: Int
    ) -> String {
        let creditText = resetCreditChangeText(before: creditBefore, after: creditAfter)
        let usageText = resetUsageSummary(usage)
        return "ChatGPT confirmed the reset for account \(label).\n\n\(usageText)\n\(creditText)\nVerified after \(attempts) check\(attempts == 1 ? "" : "s")."
    }

    func resetPendingMessage(
        label: String,
        accepted: Bool,
        creditBefore: Int?,
        creditAfter: Int?,
        usage: DirectUsageSnapshot?,
        detail: String
    ) -> String {
        let status = accepted
            ? "ChatGPT accepted the reset for account \(label). Usage and credit readings are still updating."
            : "Codex could not confirm whether it spent the credit for account \(label). Refresh to check the available credits."
        return "\(status)\n\n\(resetUsageSummary(usage))\n\(resetCreditChangeText(before: creditBefore, after: creditAfter))\n\n\(detail)"
    }

    func resetCreditChangeText(before: Int?, after: Int?) -> String {
        switch (before, after) {
        case let (before?, after?):
            return "Reset credits: \(before) → \(after)"
        case let (nil, after?):
            return "Reset credits now available: \(after)"
        default:
            return "Reset-credit count is still being checked."
        }
    }

    func resetUsageSummary(_ usage: DirectUsageSnapshot?) -> String {
        guard let usage else { return "Live usage is still being checked." }
        var readings: [String] = []
        if usage.fiveHourReported { readings.append("5-hour: \(usage.fiveHour.remainingPercent)% remaining") }
        if usage.weeklyReported { readings.append("Weekly: \(usage.weekly.remainingPercent)% remaining") }
        return readings.joined(separator: " · ")
    }
}
