import Foundation

struct ClaudeUsageReading: Codable, Equatable {
    struct Quota: Codable, Equatable {
        let remainingPercent: Int
        let resetAt: Date?
    }

    let fiveHour: Quota?
    let weekly: Quota?
    let observedAt: Date
}

struct ClaudeAccountSummary: Codable, Equatable {
    let id: String
    let title: String
    let email: String
    let plan: String

    var planLabel: String { plan.hasPrefix("Claude ") ? String(plan.dropFirst(7)) : plan }
}

/// A Claude Code sign-in read from an extra config folder.
struct ClaudeFolderAccount: Equatable {
    let account: ClaudeAccountSummary
    var usage: ClaudeUsageReading?

    /// Drops windows that have reset since they were read.
    func currentUsage(at now: Date = Date()) -> ClaudeUsageReading? {
        guard let usage else { return nil }
        func live(_ quota: ClaudeUsageReading.Quota?) -> ClaudeUsageReading.Quota? {
            quota.flatMap { ($0.resetAt ?? .distantFuture) > now ? $0 : nil }
        }
        let current = ClaudeUsageReading(fiveHour: live(usage.fiveHour), weekly: live(usage.weekly), observedAt: usage.observedAt)
        return current.fiveHour == nil && current.weekly == nil ? nil : current
    }
}

enum ClaudeError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}
