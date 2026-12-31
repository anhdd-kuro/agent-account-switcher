import Foundation

struct CodexAccount: Equatable {
    let selector: String
    let email: String
    let plan: String
    let fiveHourUsage: String
    let weeklyUsage: String
    let fiveHourRemaining: Int?
    let weeklyRemaining: Int?
    let lastActivity: String
    let isActive: Bool
    /// Plan type from Codex App Server, e.g. `self_serve_business_prolite`.
    var planType: String? = nil
    /// Set for a sign-in read from an extra config folder, which codex-auth cannot switch to.
    var configFolder: URL? = nil

    static func verifiedActiveEmail(in accounts: [CodexAccount]) -> String? {
        let active = accounts.filter(\.isActive)
        guard active.count == 1, let email = active.first?.email, !email.isEmpty else { return nil }
        // App Server identifies ChatGPT accounts by email, without a workspace ID.
        guard accounts.filter({ $0.email.caseInsensitiveCompare(email) == .orderedSame }).count == 1 else { return nil }
        return email
    }

    /// Pro plans and Business premium (prolite) seats only have a weekly limit; their 5-hour figure is a placeholder.
    var hasFiveHourLimit: Bool { Self.hasFiveHourLimit(plan: plan, planType: planType) }

    static func hasFiveHourLimit(plan: String, planType: String?) -> Bool {
        !(planType ?? plan).lowercased().contains("pro")
    }

    var needsLogin: Bool { fiveHourUsage == "Login expired" || weeklyUsage == "Login expired" }

    var planLabel: String { Self.planLabel(plan: plan, planType: planType) }

    /// Display name for the plan, e.g. "Pro", "Business · Premium" (`self_serve_business_prolite`).
    static func planLabel(plan: String, planType: String?) -> String {
        let known = [planType, plan].compactMap { $0?.lowercased() }.first { !$0.isEmpty && $0 != "unknown" }
        guard let raw = known else { return "Unknown" }
        if raw.contains("business") || raw.contains("team") || raw.contains("enterprise") {
            let tier = raw.contains("enterprise") ? "Enterprise" : "Business"
            return "\(tier) · \(raw.contains("pro") ? "Premium" : "Standard")"
        }
        switch raw {
        case "prolite": return "Pro Lite"
        default: return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }
}

struct ResetCredit: Equatable {
    let id: String
    let title: String
    let resetType: String
    let status: String
    let grantedAt: Date?
    let expiresAt: Date?
}

struct ResetCreditsSnapshot: Equatable {
    let availableCount: Int?
    let credits: [ResetCredit]
    let lastUpdatedText: String
    let lastError: String?
    var needsLogin = false

    static let loginRequired = Self(
        availableCount: nil, credits: [], lastUpdatedText: "never",
        lastError: "Sign-in required", needsLogin: true
    )

    var availableCredits: [ResetCredit] {
        credits.filter { $0.status.lowercased() == "available" }
    }

    var displayCount: Int? {
        availableCount ?? (credits.isEmpty ? nil : availableCredits.count)
    }
}

struct CodexResetBalance: Codable, Equatable {
    let count: Int
    let observedAt: Date
    let validUntil: Date
    /// Expiry of each available credit, when every credit reported one.
    var expiries: [Date]? = nil
}

struct UsageLimitWindowSnapshot: Equatable, Codable {
    let remainingPercent: Int
    let resetAt: Date?
}

struct DirectUsageSnapshot: Equatable, Codable {
    let fiveHour: UsageLimitWindowSnapshot
    let weekly: UsageLimitWindowSnapshot
    var planType: String? = nil
    var fiveHourReported = true
    var weeklyReported = true
}

struct CodexFolderReading: Equatable {
    let email: String
    let planType: String?
    let usage: DirectUsageSnapshot?

    /// Accounts signed in to extra folders that codex-auth does not list, once per email.
    static func unlisted(_ readings: [(folder: URL, reading: CodexFolderReading)], in accounts: [CodexAccount]) -> [CodexAccount] {
        var seen = Set(accounts.map { $0.email.lowercased() })
        return readings.compactMap { folder, reading in
            guard seen.insert(reading.email.lowercased()).inserted else { return nil }
            return CodexAccount(selector: "", email: reading.email, plan: reading.planType ?? "unknown", fiveHourUsage: "-", weeklyUsage: "-",
                                fiveHourRemaining: nil, weeklyRemaining: nil, lastActivity: "-", isActive: false,
                                planType: reading.planType, configFolder: folder)
        }
    }
}

enum CodexFolderResult {
    case success(CodexFolderReading)
    case signedOut
    case failure
}

struct ResetConsumeReceipt {
    let usageBefore: DirectUsageSnapshot?
    let creditCountBefore: Int?
}

struct ResetVerificationOutcome {
    let resetSnapshot: ResetCreditsSnapshot?
    let usageSnapshot: DirectUsageSnapshot?
    let creditConfirmed: Bool
    let usageConfirmed: Bool
    let attempts: Int
    let detail: String
}

enum ResetCreditsFetchResult {
    case success(ResetCreditsSnapshot)
    case loginRequired
    case failure(String)
}

enum ResetCreditRedemptionResult {
    case success(ResetConsumeReceipt)
    case unconfirmed(ResetConsumeReceipt)
    case failure(String)
}

enum DirectUsageFetchResult {
    case success(DirectUsageSnapshot)
    case failure(String)
}

enum CodexAccountOrdering {
    static func priority(label: String) -> Int {
        switch label {
        case "L": return 0
        case "A": return 1
        default: return 10
        }
    }
}

struct ResetConfirmation {
    let creditConfirmed: Bool
    let usageConfirmed: Bool

    init(currentCreditCount: Int?, receipt: ResetConsumeReceipt, usage: DirectUsageSnapshot?) {
        if let before = receipt.creditCountBefore {
            creditConfirmed = currentCreditCount.map { $0 < before } ?? false
        } else {
            creditConfirmed = true
        }
        guard let before = receipt.usageBefore, let usage else {
            usageConfirmed = false
            return
        }
        func refilled(_ previous: UsageLimitWindowSnapshot, _ current: UsageLimitWindowSnapshot) -> Bool {
            guard current.remainingPercent >= 95 else { return false }
            if current.remainingPercent > previous.remainingPercent { return true }
            guard let old = previous.resetAt, let new = current.resetAt else { return false }
            return new > old
        }
        let short = before.fiveHourReported && usage.fiveHourReported && refilled(before.fiveHour, usage.fiveHour)
        let weekly = before.weeklyReported && usage.weeklyReported && refilled(before.weekly, usage.weekly)
        usageConfirmed = short || weekly
    }
}
