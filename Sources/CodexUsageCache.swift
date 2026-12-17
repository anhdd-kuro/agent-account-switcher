import CryptoKit
import Foundation

struct CodexUsageCache {
    private struct Reading: Codable {
        let snapshot: DirectUsageSnapshot
        let observedAt: Date
    }

    private let defaults: UserDefaults
    private let scope: String

    init(defaults: UserDefaults = .standard, scope: String = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? "") {
        self.defaults = defaults
        self.scope = scope
    }

    func record(_ snapshot: DirectUsageSnapshot, for account: CodexAccount, at now: Date = Date()) {
        guard account.isActive else { return }
        recordVerified(snapshot, for: account, at: now)
    }

    func recordVerified(_ snapshot: DirectUsageSnapshot, for account: CodexAccount, at now: Date = Date()) {
        guard !account.email.isEmpty, snapshot.fiveHourReported || snapshot.weeklyReported,
              let data = try? PropertyListEncoder().encode(Reading(snapshot: snapshot, observedAt: now)) else { return }
        defaults.set(data, forKey: key(for: account))
    }

    func snapshots(for accounts: [CodexAccount], at now: Date = Date()) -> [String: DirectUsageSnapshot] {
        let byEmail = Dictionary(grouping: accounts, by: { $0.email.lowercased() })
        var snapshots: [String: DirectUsageSnapshot] = [:]
        for account in accounts where !account.isActive && byEmail[account.email.lowercased()]?.count == 1 {
            snapshots[account.email] = snapshot(for: account, at: now)
        }
        return snapshots
    }

    private func snapshot(for account: CodexAccount, at now: Date) -> DirectUsageSnapshot? {
        guard let data = defaults.data(forKey: key(for: account)),
              let reading = try? PropertyListDecoder().decode(Reading.self, from: data),
              reading.observedAt <= now else { return nil }
        func isCurrent(_ window: UsageLimitWindowSnapshot, duration: TimeInterval) -> Bool {
            let latestExpiry = reading.observedAt.addingTimeInterval(duration)
            return (0...100).contains(window.remainingPercent) && now < min(window.resetAt ?? latestExpiry, latestExpiry)
        }
        var snapshot = reading.snapshot
        snapshot.fiveHourReported = snapshot.fiveHourReported && isCurrent(snapshot.fiveHour, duration: 5 * 60 * 60)
        snapshot.weeklyReported = snapshot.weeklyReported && isCurrent(snapshot.weekly, duration: 7 * 24 * 60 * 60)
        return snapshot.fiveHourReported || snapshot.weeklyReported ? snapshot : nil
    }

    private func key(for account: CodexAccount) -> String {
        let identity = "\(scope)\u{0}\(account.email.lowercased())\u{0}\(account.plan.lowercased())"
        let digest = SHA256.hash(data: Data(identity.utf8))
        return "codexQuota.v1." + digest.map { String(format: "%02x", $0) }.joined()
    }
}
