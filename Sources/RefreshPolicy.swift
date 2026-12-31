import Foundation

enum RefreshPolicy {
    static let quotaLimit = 4

    static func savedQuotaLimit(refreshingActive: Bool) -> Int {
        quotaLimit - (refreshingActive ? 1 : 0)
    }

    static func shouldRefresh(lastRefresh: Date?, now: Date = Date(), ttl: TimeInterval, force: Bool) -> Bool {
        guard !force else { return true }
        guard let lastRefresh else { return true }
        return now.timeIntervalSince(lastRefresh) >= ttl
    }
}
