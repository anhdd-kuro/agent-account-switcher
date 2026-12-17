import CryptoKit
import Foundation

struct CodexResetBalanceCache {
    private static let maximumAge: TimeInterval = 24 * 60 * 60
    private let defaults: UserDefaults
    private let scope: String

    init(defaults: UserDefaults = .standard, scope: String = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? "") {
        self.defaults = defaults
        self.scope = scope
    }

    func record(_ snapshot: ResetCreditsSnapshot, for account: CodexAccount, at now: Date = Date()) {
        guard account.isActive, !account.email.isEmpty else { return }
        if snapshot.needsLogin || account.needsLogin {
            invalidate(for: account)
            return
        }
        guard snapshot.lastError == nil, let count = snapshot.availableCount, count >= 0 else { return }
        let timeout = now.addingTimeInterval(Self.maximumAge)
        let credits = snapshot.availableCredits
        let expiries = credits.compactMap(\.expiresAt).sorted()
        // With every expiry known, each credit drops out on its own date; otherwise the first expiry ends the count.
        let balance = credits.count == count && expiries.count == count && count > 0
            ? CodexResetBalance(count: count, observedAt: now, validUntil: min(timeout, expiries[count - 1]), expiries: expiries)
            : CodexResetBalance(count: count, observedAt: now, validUntil: min(timeout, expiries.first ?? timeout))
        guard balance.validUntil > now else {
            invalidate(for: account)
            return
        }
        guard let data = try? PropertyListEncoder().encode(balance) else { return }
        defaults.set(data, forKey: key(for: account))
    }

    func invalidate(for account: CodexAccount) {
        defaults.removeObject(forKey: key(for: account))
    }

    func balances(for accounts: [CodexAccount], at now: Date = Date()) -> [String: CodexResetBalance] {
        let byEmail = Dictionary(grouping: accounts, by: { $0.email.lowercased() })
        var result: [String: CodexResetBalance] = [:]
        for account in accounts where !account.isActive && !account.needsLogin && byEmail[account.email.lowercased()]?.count == 1 {
            let key = key(for: account)
            guard let data = defaults.data(forKey: key),
                  let balance = try? PropertyListDecoder().decode(CodexResetBalance.self, from: data),
                  balance.count >= 0, balance.observedAt <= now else { continue }
            guard now < min(balance.validUntil, balance.observedAt.addingTimeInterval(Self.maximumAge)) else {
                defaults.removeObject(forKey: key)
                continue
            }
            if let expiries = balance.expiries {
                let remaining = expiries.filter { $0 > now }
                result[account.email] = CodexResetBalance(count: remaining.count, observedAt: balance.observedAt,
                                                          validUntil: balance.validUntil, expiries: remaining)
            } else {
                result[account.email] = balance
            }
        }
        return result
    }

    private func key(for account: CodexAccount) -> String {
        let identity = "\(scope)\u{0}\(account.email.lowercased())\u{0}\(account.plan.lowercased())"
        let digest = SHA256.hash(data: Data(identity.utf8))
        return "codexResetBalance.v1." + digest.map { String(format: "%02x", $0) }.joined()
    }
}
