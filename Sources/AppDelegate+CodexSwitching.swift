import AppKit
import Foundation

extension AppDelegate {
    func confirmSwitchPreview(for account: CodexAccount) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Switch to \(preferences.displayLabel(for: account))?"
        alert.informativeText = "Codex will relaunch after switching."
        alert.addButton(withTitle: "Switch")
        alert.addButton(withTitle: "Cancel")
        return alert.runAbovePanel() == .alertFirstButtonReturn
    }

    func switchTo(query: String) {
        guard !isSwitching, !isRedeemingReset else { return }
        clearArmedSwitch()
        let matching = accounts.filter { $0.email.caseInsensitiveCompare(query) == .orderedSame }
        guard matching.count <= 1 else {
            showAlert(title: "Switch unavailable", message: "More than one saved workspace uses this email address.")
            return
        }
        guard let target = matching.first, !target.isActive else { return }
        if target.needsLogin {
            showAlert(
                title: "Account needs login",
                message: "Account \(preferences.displayLabel(for: target)) has an expired Codex session. Re-login it with Add Account with Device Code, then refresh."
            )
            refreshAccounts(force: true)
            return
        }
        if !preferences.confirmBeforeSwitching, !confirmSwitchPreview(for: target) {
            return
        }
        isSwitching = true
        let previous = accounts.first(where: { $0.isActive })
        let switchStatusAnimationGeneration = beginStatusAnimation(title: "Switching")
        refreshAccountPanelContentIfVisible()

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let switchResult = self.commands.switchCodexAccount(target.email)
            if switchResult.status != 0 {
                DispatchQueue.main.async {
                    self.recordSwitch(from: previous, to: target, automatic: false, reason: "auth switch", result: "failed")
                    self.isSwitching = false
                    self.endStatusAnimation()
                    self.updateStatusTitle()
                    self.showAlert(title: "Switch failed", message: switchResult.output)
                    self.refreshAccounts(force: true)
                }
                return
            }

            let verification = self.commands.verifyActiveAccount(expectedEmail: target.email)
            guard verification.status == 0 else {
                var rollbackMessage = "Verification failed: \(verification.output)"
                if let previous {
                    let rollback = self.commands.switchCodexAccount(previous.email)
                    rollbackMessage += rollback.status == 0 ? "\nThe previous account was restored." : "\nRollback also failed: \(rollback.output)"
                }
                DispatchQueue.main.async {
                    self.recordSwitch(from: previous, to: target, automatic: false, reason: "verification", result: "rolled back")
                    self.isSwitching = false
                    self.endStatusAnimation()
                    self.updateStatusTitle()
                    self.showAlert(title: "Switch could not be verified", message: rollbackMessage)
                    self.refreshAccounts(force: true)
                }
                return
            }

            let restartResult = self.restartCodexApp()
            DispatchQueue.main.async {
                self.isSwitching = false
                if restartResult.status != 0 {
                    self.recordSwitch(from: previous, to: target, automatic: false, reason: "desktop relaunch", result: "account changed; relaunch failed")
                    self.showAlert(title: "Codex relaunch failed", message: restartResult.output)
                } else {
                    UserDefaults.standard.set(Date(), forKey: self.lastSwitchDateDefaultsKey)
                    self.recordSwitch(from: previous, to: target, automatic: false, reason: "manual", result: "verified")
                }
                self.refreshAccounts(force: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    guard let self, !self.isSwitching else { return }
                    self.endStatusAnimation(expectedGeneration: switchStatusAnimationGeneration)
                    self.updateStatusTitle()
                }
            }
        }
    }

    func checkUsageReminder() {
        guard preferences.remindersEnabled, let active = accounts.first(where: { $0.isActive }) else { return }
        checkUsageReminder(account: active, metric: "5hr", percent: active.fiveHourRemaining)
        checkUsageReminder(account: active, metric: "Weekly", percent: active.weeklyRemaining)
    }

    func checkUsageReminder(account: CodexAccount, metric: String, percent: Int?) {
        guard let percent else { return }
        let threshold = preferences.reminderThreshold
        let key = "\(account.email)|\(metric)|\(threshold)"
        if percent <= threshold {
            guard !notifiedLowUsageKeys.contains(key) else { return }
            notifiedLowUsageKeys.insert(key)
            sendUsageReminder(account: account, metric: metric, percent: percent)
        } else {
            notifiedLowUsageKeys.remove(key)
        }
    }

    func sendUsageReminder(account: CodexAccount, metric: String, percent: Int) {
        let label = preferences.displayLabel(for: account)
        sendNotification(
            title: "Codex usage is low",
            subtitle: "\(label) · \(metric) \(percent)%",
            body: "\(account.email) is at or below \(preferences.reminderThreshold)%."
        )
    }

    func runAccountMaintenance(title: String, args: [String], restartAfterSuccess: Bool = false) {
        guard !isSwitching, !isRedeemingReset else { return }
        isSwitching = true
        refreshUI()

        Task.detached(priority: .userInitiated) { [self] in
            let result = args.first == "login"
                ? await self.commands.signInToCodex(deviceCode: args.contains("--device-auth")) {
                    await self.codex.isVerifiedLogin(email: $0)
                }
                : self.commands.runCodexAuth(args)
            let restartResult = result.status == 0 && restartAfterSuccess ? self.restartCodexApp() : nil
            await MainActor.run {
                self.isSwitching = false
                if result.status != 0 {
                    self.showAlert(title: "\(title) failed", message: result.output)
                } else if let restartResult, restartResult.status != 0 {
                    self.showAlert(title: "Codex relaunch failed", message: restartResult.output)
                }
                self.refreshAccounts(force: true)
            }
        }
    }
}
