import AppKit
import Foundation

extension AppDelegate {
    func checkForUpdates(from anchor: NSView?) {
        guard let url = URL(string: "https://api.github.com/repos/lordydord/Codex-Account-Switcher/releases/latest") else { return }
        let checking = settingsPopoverMessage("Checking for updates…", width: 292)
        let pending = showSettingsPopover(from: anchor, title: "Updates", rows: [checking], primary: nil, cancel: "Close")
        updateHealthTitle = "Checking"
        updateHealthTone = .orange
        refreshAccountPanelContentIfVisible()

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self, weak anchor, weak pending] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.refreshAccountPanelContentIfVisible() }

                func showResult(_ message: String, releaseURL: URL? = nil) {
                    guard let pending, pending === self.settingsPopover, pending.isShown else { return }
                    let result = self.settingsPopoverMessage(message, width: 292)
                    self.showSettingsPopover(from: anchor, title: "Updates", rows: [result],
                                             primary: releaseURL == nil ? nil : "Open Release", cancel: "Close") {
                        if let releaseURL { NSWorkspace.shared.open(releaseURL) }
                        return nil
                    }
                }

                if let error {
                    self.updateHealthTitle = "Error"
                    self.updateHealthTone = .red
                    showResult(error.localizedDescription)
                    return
                }

                guard let data,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = object["tag_name"] as? String else {
                    self.updateHealthTitle = "Unknown"
                    self.updateHealthTone = .orange
                    showResult("GitHub did not return a readable release.")
                    return
                }

                let latestVersion = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                let currentVersion = self.currentAppVersion()
                if self.version(latestVersion, isNewerThan: currentVersion) {
                    self.updateHealthTitle = tag
                    self.updateHealthTone = .orange
                    let releaseURL = (object["html_url"] as? String).flatMap(URL.init(string:))
                    showResult("Version \(tag) is available.", releaseURL: releaseURL)
                } else {
                    self.updateHealthTitle = "Current"
                    self.updateHealthTone = .green
                    showResult("Version \(currentVersion) is up to date.")
                }
            }
        }.resume()
    }

    func currentAppVersion() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func version(_ left: String, isNewerThan right: String) -> Bool {
        let leftParts = left.split(separator: ".").map { Int($0) ?? 0 }
        let rightParts = right.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let leftValue = index < leftParts.count ? leftParts[index] : 0
            let rightValue = index < rightParts.count ? rightParts[index] : 0
            if leftValue != rightValue {
                return leftValue > rightValue
            }
        }
        return false
    }

    func recordSwitch(from: CodexAccount?, to: CodexAccount?, automatic: Bool, reason: String, result: String) {
        let entry = SwitchHistoryEntry(
            date: Date(),
            fromLabel: from.map(preferences.displayLabel(for:)) ?? "?",
            toLabel: to.map(preferences.displayLabel(for:)) ?? "?",
            automatic: automatic,
            reason: reason,
            result: result
        )
        var entries = switchHistory()
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(30))
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: switchHistoryDefaultsKey)
        }
    }

    func switchHistory() -> [SwitchHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: switchHistoryDefaultsKey) else { return [] }
        return (try? JSONDecoder().decode([SwitchHistoryEntry].self, from: data)) ?? []
    }

    func recordReset(
        label: String,
        result: String,
        creditBefore: Int?,
        creditAfter: Int?,
        usage: DirectUsageSnapshot?,
        detail: String
    ) {
        let entry = ResetHistoryEntry(
            date: Date(),
            accountLabel: label,
            result: result,
            creditBefore: creditBefore,
            creditAfter: creditAfter,
            fiveHourRemaining: usage?.fiveHour.remainingPercent,
            weeklyRemaining: usage?.weekly.remainingPercent,
            detail: detail
        )
        var entries = resetHistory()
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(30))
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: resetHistoryDefaultsKey)
        }
    }

    func resetHistory() -> [ResetHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: resetHistoryDefaultsKey) else { return [] }
        return (try? JSONDecoder().decode([ResetHistoryEntry].self, from: data)) ?? []
    }

    func diagnosticsText() -> String {
        let version = currentAppVersion()
        let auth = commands.codexAuthPath() == nil ? "missing" : "available"
        let desktop = FileManager.default.fileExists(atPath: DesktopApplication.path) ? DesktopApplication.name : "missing"
        let entries = switchHistory().prefix(12).map { entry in
            let stamp = DateFormatter.diagnosticStamp.string(from: entry.date)
            return "\(stamp) | \(entry.fromLabel)->\(entry.toLabel) | \(entry.automatic ? "automatic" : "manual") | \(entry.reason) | \(entry.result)"
        }
        let resetEntries = resetHistory().prefix(8).map { entry in
            let stamp = DateFormatter.diagnosticStamp.string(from: entry.date)
            let credits = resetCreditChangeText(before: entry.creditBefore, after: entry.creditAfter)
            let usage = entry.fiveHourRemaining.map { "5h \($0)%" } ?? "5h ?"
            let weekly = entry.weeklyRemaining.map { "weekly \($0)%" } ?? "weekly ?"
            return "\(stamp) | reset \(entry.accountLabel) | \(entry.result) | \(credits) | \(usage), \(weekly) | \(entry.detail)"
        }
        return ([
            "AI Account Switcher \(version)",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "codex-auth: \(auth)",
            "desktop: \(desktop)",
            "saved accounts: \(accounts.count)",
            "auto switch: \(preferences.autoSwitchMode.rawValue)",
            "auto resume: \(preferences.autoResumeMode.rawValue)",
            "refresh: \(lastUpdatedText())",
            "switch history:"
        ] + (entries.isEmpty ? ["none"] : entries) + [
            "reset history:"
        ] + (resetEntries.isEmpty ? ["none"] : resetEntries)).joined(separator: "\n")
    }

    func showDiagnostics(from anchor: NSView?) {
        let text = diagnosticsText()
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 344, height: 200))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let detail = NSTextView(frame: scroll.contentView.bounds)
        detail.string = text
        detail.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        detail.isEditable = false
        detail.isVerticallyResizable = true
        detail.autoresizingMask = [.width]
        detail.textContainer?.widthTracksTextView = true
        scroll.documentView = detail
        showSettingsPopover(from: anchor, title: "Diagnostics", width: 372, rows: [scroll], primary: "Copy", cancel: "Close") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return nil
        }
    }
}
