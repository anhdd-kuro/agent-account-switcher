import Foundation

struct AntigravityQuotaGroup: Equatable {
    let id: String
    let title: String
    var fiveHour: UsageLimitWindowSnapshot?
    var weekly: UsageLimitWindowSnapshot?

    var isEmpty: Bool { fiveHour == nil && weekly == nil }

    /// Short 1-character prefix so labels like `G5h` and `C7d` fit cleanly inside `UsageBarRowView`.
    var barPrefix: String {
        let lower = id.lowercased()
        if lower == "gemini-models" || lower == "gemini" { return "G" }
        if lower == "3p-models" || lower == "3p" { return "C" }
        let alnum = title.first(where: { $0.isLetter || $0.isNumber })
        return alnum.map { String($0).uppercased() } ?? "A"
    }

    func current(at now: Date) -> Self {
        func live(_ window: UsageLimitWindowSnapshot?) -> UsageLimitWindowSnapshot? {
            window.flatMap { ($0.resetAt ?? .distantFuture) > now ? $0 : nil }
        }
        return Self(id: id, title: title, fiveHour: live(fiveHour), weekly: live(weekly))
    }
}

struct AntigravityUsage: Equatable {
    var groups: [AntigravityQuotaGroup]

    private struct Response: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                let groups: [Group]?
            }
            let data: Payload?
        }
        struct Group: Decodable {
            let id: String?
            let name: String?
            let displayName: String?
            let description: String?
            let buckets: [Bucket]?

            enum CodingKeys: String, CodingKey {
                case id
                case name
                case displayName = "display_name"
                case description
                case buckets
            }
        }
        struct Bucket: Decodable {
            let id: String?
            let name: String?
            let window: String?
            let remainingFraction: Double?
            let resetTime: String?

            enum CodingKeys: String, CodingKey {
                case id
                case name
                case window
                case remainingFraction = "remaining_fraction"
                case resetTime = "reset_time"
            }
        }
        let status: String?
        let command: Command?
    }

    /// Nil means an unreadable or failed response. An account without quota groups returns an empty value.
    static func parse(_ data: Data) -> Self? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.status?.uppercased() == "SUCCESS",
              let rawGroups = response.command?.data?.groups else {
            return nil
        }
        let parsed = rawGroups.compactMap { group -> AntigravityQuotaGroup? in
            let id = group.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = groupTitle(id: id, name: group.displayName ?? group.name, description: group.description)
            var fiveHour: UsageLimitWindowSnapshot?
            var weekly: UsageLimitWindowSnapshot?
            for bucket in group.buckets ?? [] {
                guard let fraction = bucket.remainingFraction,
                      fraction.isFinite,
                      (0...1).contains(fraction) else { continue }
                let remaining = Int((fraction * 100).rounded())
                let reset = bucket.resetTime.flatMap(parseISO8601)
                let snapshot = UsageLimitWindowSnapshot(remainingPercent: remaining, resetAt: reset)
                let key = ((bucket.window ?? "") + " " + (bucket.id ?? "") + " " + (bucket.name ?? ""))
                    .lowercased()
                    .replacingOccurrences(of: "_", with: " ")
                    .replacingOccurrences(of: "-", with: " ")
                if key.contains("5h") || key.contains("5hr") || key.contains("5 hour") || key.contains("five hour") || key.contains("five") {
                    fiveHour = tighter(fiveHour, snapshot)
                } else if key.contains("weekly") || key.contains("week") || key.contains("7d") || key.contains("7 day") {
                    weekly = tighter(weekly, snapshot)
                }
            }
            let result = AntigravityQuotaGroup(id: id.isEmpty ? title.lowercased() : id, title: title, fiveHour: fiveHour, weekly: weekly)
            return result.isEmpty ? nil : result
        }
        return Self(groups: parsed)
    }

    /// Drops windows that have reset since they were read.
    func current(at now: Date = Date()) -> Self {
        Self(groups: groups.map { $0.current(at: now) }.filter { !$0.isEmpty })
    }

    var primaryGroup: AntigravityQuotaGroup? {
        groups.first {
            let lower = $0.id.lowercased()
            return lower == "gemini-models" || lower.contains("gemini")
        } ?? groups.first
    }

    var isEmpty: Bool { groups.allSatisfy(\.isEmpty) }

    private static func tighter(_ current: UsageLimitWindowSnapshot?, _ candidate: UsageLimitWindowSnapshot) -> UsageLimitWindowSnapshot {
        guard let current else { return candidate }
        return candidate.remainingPercent < current.remainingPercent ? candidate : current
    }

    private static func groupTitle(id: String, name: String?, description: String?) -> String {
        let lower = id.lowercased()
        if lower == "gemini-models" { return "Gemini" }
        if lower == "3p-models" { return "Claude & GPT" }
        for candidate in [name, description, id] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return "Antigravity"
    }

    private static func parseISO8601(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }
}

struct AntigravityAccount: Equatable {
    static let defaultID = "default"

    let id: String
    let title: String
    /// Nil for the default `~/.gemini` profile.
    let folderPath: String?
    var usage: AntigravityUsage?
    var error: String?

    var isDefault: Bool { id == Self.defaultID }

    func current(at now: Date = Date()) -> Self {
        var copy = self
        copy.usage = usage?.current(at: now)
        return copy
    }

    static func defaultLabel(for folder: URL) -> String {
        let name = folder.lastPathComponent
        let prefix = ".gemini"
        if name.hasPrefix(prefix), name.count > prefix.count {
            let rest = name.dropFirst(prefix.count)
            if rest.first == "-" || rest.first == "_" {
                let suffix = String(rest.dropFirst())
                if !suffix.isEmpty {
                    return suffix.allSatisfy(\.isNumber) ? suffix : suffix.prefix(1).uppercased() + suffix.dropFirst()
                }
            }
        }
        return name
    }

    /// Produces a compact menu-bar badge without collapsing `01`/`02` to `0`.
    var menuBarBadge: String {
        if isDefault { return "A" }
        if title.allSatisfy(\.isNumber), let number = Int(title) {
            return String(number)
        }
        return String(title.prefix(1)).uppercased()
    }
}

struct AntigravityUsageState: Equatable {
    var isInstalled = false
    var accounts: [AntigravityAccount] = []
    var error: String?

    func current(at now: Date = Date()) -> Self {
        Self(isInstalled: isInstalled, accounts: accounts.map { $0.current(at: now) }, error: error)
    }
}
