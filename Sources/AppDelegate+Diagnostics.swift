import AppKit
import Foundation

extension AppDelegate {
    func currentAppVersion() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func recordSwitch(from: CodexAccount?, to: CodexAccount?, automatic: Bool, reason: String, result: String) {
        let entry = SwitchHistoryEntry(
            date: Date(),
            fromLabel: from.map(toolbarLabel(for:)) ?? "?",
            toLabel: to.map(toolbarLabel(for:)) ?? "?",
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
        let claudeCLI = ClaudeCLI.executable() == nil ? "missing" : "available"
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
            "saved accounts: \(accounts.filter { $0.configFolder == nil }.count)",
            "refresh: \(lastUpdatedText())",
            "Claude CLI: \(claudeCLI)",
            "Claude signed in: \(claude.active != nil)",
            "Claude session check: \(claude.updatedText)",
            "Grok Build: \(cursor.state.isInstalled ? "installed" : "not detected")",
            "OpenCode: \(openCode.state.isInstalled ? (openCode.state.error ?? "ready") : "not detected")",
            "Antigravity: \(antigravity.state.isInstalled ? "\(antigravity.state.accounts.count) profile(s)" : "not detected")",
            "config folders: \(configFolders(.codex).count) Codex, \(configFolders(.claude).count) Claude, \(configFolders(.antigravity).count) Antigravity",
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
