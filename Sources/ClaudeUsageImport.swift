import Darwin
import Foundation

enum ClaudeUsageImport {
    enum Account: String, CaseIterable {
        case personal
        case team

        init?(subscription: String) {
            let plan = subscription.lowercased().replacingOccurrences(of: "claude ", with: "", options: .anchored)
            switch plan {
            case "free", "pro", "max", "ultra": self = .personal
            case "team": self = .team
            default: return nil
            }
        }

        func defaultConfigDirectory(active: Self?, current: URL, home: URL) -> URL {
            if self == active { return current }
            let preferred = home.appendingPathComponent(self == .personal ? ".claude" : ".claude-team", isDirectory: true)
            guard active != nil, preferred.standardizedFileURL.path == current.standardizedFileURL.path else { return preferred }
            return home.appendingPathComponent(self == .personal ? ".claude-personal" : ".claude", isDirectory: true)
        }
    }

    private static let importFlag = "--import-claude-usage"
    private static let checkFlag = "--check-claude-usage-account"
    private static let maximumInputBytes = 1024 * 1024

    private struct Message: Decodable {
        let type: String
        let usage_report: UsageReport?
    }

    private struct AuthStatus: Decodable {
        let loggedIn: Bool
        let authMethod: String?
        let subscriptionType: String?
    }

    static func account(fromAuthStatus data: Data) -> Account? {
        guard let status = try? JSONDecoder().decode(AuthStatus.self, from: data),
              status.loggedIn, status.authMethod == "claude.ai", let subscription = status.subscriptionType else { return nil }
        return Account(subscription: subscription)
    }

    private struct UsageReport: Decodable {
        struct RateLimits: Decodable {
            let limits: [Limit]

            init(from decoder: Decoder) throws {
                let report = try decoder.container(keyedBy: CodingKeys.self)
                guard var rows = try? report.nestedUnkeyedContainer(forKey: .limits) else {
                    limits = []
                    return
                }
                var parsed: [Limit] = []
                while !rows.isAtEnd {
                    let row = try rows.superDecoder()
                    if let limit = try? Limit(from: row) { parsed.append(limit) }
                }
                limits = parsed
            }

            private enum CodingKeys: String, CodingKey { case limits }
        }

        let rate_limits: RateLimits?
    }

    private struct Limit: Decodable {
        struct Scope: Decodable {
            struct Label: Decodable { let display_name: String }
            let model: Label?
            let surface: Label?
        }

        let kind: String
        let percent: Double
        let resets_at: String?
        let scope: Scope?

        func quota(at now: Date) -> ClaudeUsageReading.Quota? {
            guard scope?.model == nil, scope?.surface == nil, (0...100).contains(percent) else { return nil }
            var reset: Date?
            if let resets_at {
                guard let parsed = futureDate(resets_at, now: now) else { return nil }
                reset = parsed
            }
            return .init(remainingPercent: Int((100 - percent).rounded()), resetAt: reset)
        }
    }

    private static func futureDate(_ text: String, now: Date) -> Date? {
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? fractional.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text)), date > now else { return nil }
        return date
    }

    private struct ControlMessage: Decodable {
        struct Reply: Decodable {
            let subtype: String?
            let request_id: String?
            let response: Report?
        }
        struct Report: Decodable { let rate_limits: Windows? }
        struct Windows: Decodable {
            let five_hour: Window?
            let seven_day: Window?
        }
        struct Window: Decodable {
            let utilization: Double?
            let resets_at: String?

            func quota(at now: Date) -> ClaudeUsageReading.Quota? {
                guard let utilization, (0...100).contains(utilization) else { return nil }
                let reset = resets_at.flatMap { futureDate($0, now: now) }
                guard resets_at == nil || reset != nil else { return nil }
                return .init(remainingPercent: Int((100 - utilization).rounded()), resetAt: reset)
            }
        }
        let type: String
        let response: Reply?
    }

    /// Reads the reply to a `get_usage` control request.
    static func controlReading(from data: Data, requestID: String, now: Date) -> ClaudeUsageReading? {
        guard data.count <= maximumInputBytes else { return nil }
        let decoder = JSONDecoder()
        for line in data.split(separator: 10) {
            guard let message = try? decoder.decode(ControlMessage.self, from: line), message.type == "control_response",
                  let reply = message.response, reply.request_id == requestID else { continue }
            guard reply.subtype == "success" else { return nil }
            let limits = reply.response?.rate_limits
            let fiveHour = limits?.five_hour?.quota(at: now)
            let weekly = limits?.seven_day?.quota(at: now)
            return fiveHour == nil && weekly == nil ? nil : .init(fiveHour: fiveHour, weekly: weekly, observedAt: now)
        }
        return nil
    }

    static func reading(from data: Data, now: Date) -> ClaudeUsageReading? {
        guard data.count <= maximumInputBytes else { return nil }
        let decoder = JSONDecoder()
        for line in data.split(separator: 10).reversed() {
            guard let message = try? decoder.decode(Message.self, from: line),
                  message.type == "assistant", let report = message.usage_report else { continue }
            let rows = report.rate_limits?.limits ?? []
            let fiveHour = rows.lazy.filter { $0.kind == "session" }.compactMap { $0.quota(at: now) }.first
            let weekly = rows.lazy.filter { $0.kind == "weekly_all" }.compactMap { $0.quota(at: now) }.first
            guard fiveHour != nil || weekly != nil else { return nil }
            return .init(fiveHour: fiveHour, weekly: weekly, observedAt: now)
        }
        return nil
    }

    static func latest(for account: Account, now: Date = Date(), directory: URL? = nil) -> ClaudeUsageReading? {
        ClaudeStatusline.latest(now: now, cache: cacheURL(for: account, directory: directory))
    }

    static func runIfRequested(arguments: [String]) -> Int32? {
        guard let flag = arguments.first, flag == importFlag || flag == checkFlag else { return nil }
        guard arguments.count == 2, let account = Account(rawValue: arguments[1]) else {
            return fail("Select personal or team for the Claude Code report.", status: 64)
        }
        if flag == checkFlag {
            let data = try? readReport(.standardInput, maximumBytes: 16384)
            guard let data, self.account(fromAuthStatus: data) == account else {
                return fail("Sign in to Claude \(account.rawValue.capitalized) in this config folder, then run the command again.", status: 65)
            }
            return 0
        }
        do {
            guard try capture(input: .standardInput, account: account) else {
                return fail("Claude Code /usage reported no supported quota windows.", status: 65)
            }
            print("Imported Claude \(account.rawValue.capitalized) quota.")
            return 0
        } catch {
            return fail("Could not import Claude Code usage.", status: 74)
        }
    }

    static func capture(input: FileHandle, account: Account, directory: URL? = nil, now: Date = Date()) throws -> Bool {
        guard let data = try readReport(input, maximumBytes: maximumInputBytes),
              let reading = reading(from: data, now: now) else { return false }
        try store(reading, for: account, directory: directory)
        return true
    }

    static func store(_ reading: ClaudeUsageReading, for account: Account, directory: URL? = nil) throws {
        let destination = cacheURL(for: account, directory: directory)
        let folder = destination.deletingLastPathComponent()
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = folder.appendingPathComponent(".usage-\(UUID().uuidString)")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { try? manager.removeItem(at: temporary) }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try output.write(contentsOf: JSONEncoder().encode(reading))
        try output.close()
        guard rename(temporary.path, destination.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func readReport(_ input: FileHandle, maximumBytes: Int) throws -> Data? {
        var data = Data()
        let readLimit = maximumBytes + 1
        while data.count < readLimit, let chunk = try input.read(upToCount: readLimit - data.count), !chunk.isEmpty {
            data.append(chunk)
        }
        return data.count <= maximumBytes ? data : nil
    }

    private static func cacheURL(for account: Account, directory: URL?) -> URL {
        let root = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AI Account Switcher/claude-usage-import", isDirectory: true)
        return root.appendingPathComponent("\(account.rawValue).json")
    }

    private static func fail(_ message: String, status: Int32) -> Int32 {
        try? FileHandle.standardError.write(contentsOf: Data("\(message)\n".utf8))
        return status
    }
}
