import CoreFoundation
import CryptoKit
import Darwin
import Foundation

final class CodexClient {
    typealias Status = (usage: DirectUsageFetchResult, resets: ResetCreditsFetchResult)

    private let commands: CodexCommands
    private let executable: String?
    private let timeout: TimeInterval
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "CodexAppServer", qos: .utility)
    private var redemptionAttempts: [Redemption: RedemptionAttempt] = [:]

    private struct Redemption: Hashable {
        let email: String
        let creditID: String

        var defaultsKey: String {
            let digest = SHA256.hash(data: Data("\(email)\u{0}\(creditID)".utf8))
            return "codexResetRedemption.v1." + digest.map { String(format: "%02x", $0) }.joined()
        }
    }

    private struct RedemptionAttempt {
        let key: UUID
        let baseline: ResetConsumeReceipt
    }

    init(commands: CodexCommands = CodexCommands(), executable: String? = nil,
         timeout: TimeInterval = 20, defaults: UserDefaults = .standard) {
        self.commands = commands
        self.executable = executable
        self.timeout = timeout
        self.defaults = defaults
    }

    static func verifiedActiveEmail(in accounts: [CodexAccount]) -> String? {
        let active = accounts.filter(\.isActive)
        guard active.count == 1, let email = active.first?.email, !email.isEmpty else { return nil }
        // App Server identifies ChatGPT accounts by email, without a workspace ID.
        guard accounts.filter({ $0.email.caseInsensitiveCompare(email) == .orderedSame }).count == 1 else { return nil }
        return email
    }

    func fetchStatus(for accounts: [CodexAccount]) async -> (
        usage: [String: DirectUsageSnapshot], resets: [String: ResetCreditsSnapshot], usageError: String?
    ) {
        let identityError = "Codex App Server could not verify a unique active account."
        var resets: [String: ResetCreditsSnapshot] = [:]
        for account in accounts {
            resets[account.email] = notice(account.isActive
                ? identityError
                : "Switch to this account to check reset credits.")
        }
        guard let email = Self.verifiedActiveEmail(in: accounts) else { return ([:], resets, identityError) }
        let status = await fetchVerifiedStatus(email: email)
        let usage: [String: DirectUsageSnapshot]
        let usageError: String?
        switch status.usage {
        case .success(let snapshot):
            usage = [email: snapshot]
            usageError = nil
        case .failure(let message):
            usage = [:]
            usageError = message
        }
        switch status.resets {
        case .success(let snapshot): resets[email] = snapshot
        case .loginRequired: resets[email] = .loginRequired
        case .failure(let message): resets[email] = notice(message)
        }
        return (usage, resets, usageError)
    }

    func fetchVerifiedStatus(email: String) async -> Status {
        await perform {
            do {
                let server = try self.connect()
                let planType = try server.verify(email: email)
                let result = try server.request("account/rateLimits/read")
                return Self.parseStatus(result, planType: planType)
            } catch {
                return (.failure(error.localizedDescription), self.resetError(error))
            }
        }
    }

    /// Each folder is its own Codex home, so the official CLI manages that sign-in as usual.
    func folderUsage(_ folders: [URL]) -> [URL: CodexFolderResult] {
        var results: [URL: CodexFolderResult] = [:]
        for folder in folders {
            do {
                let server = try connect(codexHome: folder)
                let identity = try server.identity()
                let result = try server.request("account/rateLimits/read")
                guard case .success(let usage) = Self.parseStatus(result, planType: identity.planType).usage else {
                    results[folder] = .success(CodexFolderReading(email: identity.email, planType: identity.planType, usage: nil))
                    continue
                }
                results[folder] = .success(CodexFolderReading(email: identity.email, planType: usage.planType ?? identity.planType, usage: usage))
            } catch {
                results[folder] = (error as? CodexAppServerError) == .loginRequired ? .signedOut : .failure
            }
        }
        return results
    }

    // Manual Refresh and the slower automatic saved-account read supply a listing.
    // Never switch the shared login, refresh its credentials, or publish inactive reset credits.
    func savedUsage(listing: String, skipping known: Set<String> = [], export: (URL) -> Bool) -> [String: DirectUsageSnapshot] {
        guard let rows = CodexAuthListJSON.parse(listing) else { return [:] }
        let grouped = Dictionary(grouping: rows) { $0.email.lowercased() }
        let candidates = rows.filter { !$0.isActive && grouped[$0.email.lowercased()]?.count == 1 && $0.accountKey?.isEmpty == false && !known.contains($0.email.lowercased()) }
        guard !candidates.isEmpty else { return [:] }
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("codex-quota-" + UUID().uuidString)
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        do {
            try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: permissions)
            defer { try? files.removeItem(at: root) }
            let exports = root.appendingPathComponent("exports")
            try files.createDirectory(at: exports, withIntermediateDirectories: false, attributes: permissions)
            guard export(exports) else { return [:] }
            let logins = candidates.compactMap { row -> (String, Data)? in
                guard let key = row.accountKey, let data = Self.sessionLogin(key: key, in: exports) else { return nil }
                return (row.email, data)
            }
            try files.removeItem(at: exports)
            var usage: [String: DirectUsageSnapshot] = [:]
            for (email, login) in logins {
                do {
                    let home = root.appendingPathComponent(UUID().uuidString)
                    try files.createDirectory(at: home, withIntermediateDirectories: false, attributes: permissions)
                    defer { try? files.removeItem(at: home) }
                    try login.write(to: home.appendingPathComponent("auth.json"), options: .withoutOverwriting)
                    let server = try connect(home: home)
                    let plan = try server.verify(email: email)
                    let result = try server.request("account/rateLimits/read")
                    if case .success(let snapshot) = Self.parseStatus(result, planType: plan).usage {
                        usage[email] = snapshot
                    }
                } catch { continue }
            }
            return usage
        } catch { return [:] }
    }

    private static func sessionLogin(key: String, in directory: URL) -> Data? {
        // codex-auth names exported snapshots by the unpadded base64url account key.
        let name = Data(key.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
        let file = directory.appendingPathComponent(name + ".auth.json")
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let data = try? Data(contentsOf: file),
              let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (auth["auth_mode"] as? String ?? "chatgpt") == "chatgpt",
              let tokens = auth["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String, !access.isEmpty,
              let identity = tokens["id_token"] as? String, !identity.isEmpty else { return nil }
        // A temporary CLI must never rotate a saved login's single-use refresh token.
        var session = tokens.filter { ["id_token", "access_token", "account_id"].contains($0.key) }
        session["refresh_token"] = ""
        var login: [String: Any] = ["auth_mode": "chatgpt", "tokens": session]
        login["last_refresh"] = auth["last_refresh"]
        return try? JSONSerialization.data(withJSONObject: login)
    }

    func isVerifiedLogin(email: String) async -> Bool {
        await perform {
            do {
                let server = try self.connect()
                _ = try server.verify(email: email)
                return true
            } catch {
                return false
            }
        }
    }

    func consumeResetCredit(email: String, creditID: String) async -> ResetCreditRedemptionResult {
        guard !creditID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure("Codex App Server did not provide a usable reset credit ID.")
        }
        return await perform {
            do {
                let server = try self.connect()
                let planType = try server.verify(email: email)
                let before = Self.parseStatus(try server.request("account/rateLimits/read"), planType: planType)
                guard case .success(let creditSnapshot) = before.resets,
                      creditSnapshot.availableCredits.contains(where: { $0.id == creditID && ($0.expiresAt ?? .distantFuture) > Date() }),
                      creditSnapshot.displayCount != 0 else {
                    return .failure("The selected reset credit is no longer available. Refresh the reset list.")
                }
                _ = try server.verify(email: email)

                let attempt = Redemption(email: email.lowercased(), creditID: creditID)
                let usageBefore: DirectUsageSnapshot?
                if case .success(let snapshot) = before.usage { usageBefore = snapshot } else { usageBefore = nil }
                let storedKey = self.defaults.string(forKey: attempt.defaultsKey).flatMap(UUID.init(uuidString:))
                let record = self.redemptionAttempts[attempt] ?? RedemptionAttempt(
                    key: storedKey ?? UUID(),
                    baseline: ResetConsumeReceipt(usageBefore: usageBefore, creditCountBefore: creditSnapshot.displayCount)
                )
                self.redemptionAttempts[attempt] = record
                self.defaults.set(record.key.uuidString, forKey: attempt.defaultsKey)
                // A dropped response may follow a successful spend. A manual retry
                // uses this same key, and never substitutes another credit ID.
                let result: [String: Any]
                do {
                    result = try server.request("account/rateLimitResetCredit/consume", params: [
                        "idempotencyKey": record.key.uuidString,
                        "creditId": creditID
                    ])
                } catch {
                    if let failure = error as? CodexAppServerError, failure == .unsupported {
                        self.clearRedemption(attempt)
                        return .failure(failure.localizedDescription)
                    }
                    return .unconfirmed(record.baseline)
                }

                switch result["outcome"] as? String {
                case "reset", "alreadyRedeemed":
                    return .success(record.baseline)
                case "nothingToReset":
                    self.clearRedemption(attempt)
                    return .failure("Codex reported no eligible rate-limit window to reset.")
                case "noCredit":
                    self.clearRedemption(attempt)
                    return .failure("Codex reported no earned reset credit available.")
                default:
                    return .unconfirmed(record.baseline)
                }
            } catch {
                return .failure(error.localizedDescription)
            }
        }
    }

    private func clearRedemption(_ attempt: Redemption) {
        redemptionAttempts.removeValue(forKey: attempt)
        defaults.removeObject(forKey: attempt.defaultsKey)
    }

    private func connect(home: URL? = nil, codexHome: URL? = nil) throws -> CodexAppServerSession {
        guard let path = executable ?? commands.codexCLIPath() else {
            throw CodexAppServerError.unavailable
        }
        var environment = commands.appServerEnvironment()
        if let codexHome { environment["CODEX_HOME"] = codexHome.path }
        if let home {
            environment["CODEX_HOME"] = home.path
            environment["HOME"] = home.path
        }
        let server = try CodexAppServerSession(path: path, environment: environment, timeout: timeout, directory: home)
        _ = try server.request("initialize", params: [
            "clientInfo": ["name": "ai_account_switcher", "title": "AI Account Switcher", "version": "3.0"]
        ])
        try server.send(["method": "initialized", "params": [:]])
        return server
    }

    private func perform<T>(_ operation: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: operation()) }
        }
    }

    private func resetError(_ error: Error) -> ResetCreditsFetchResult {
        (error as? CodexAppServerError) == .loginRequired ? .loginRequired : .failure(error.localizedDescription)
    }

    private func notice(_ message: String) -> ResetCreditsSnapshot {
        ResetCreditsSnapshot(availableCount: nil, credits: [], lastUpdatedText: "never", lastError: message)
    }

    static func parseStatus(_ result: [String: Any], planType: String?) -> Status {
        // Do not show another model's quota as the aggregate Codex rate limit.
        let legacy = result["rateLimits"] as? [String: Any]
        let safeLegacy = legacy.flatMap { bucket in
            bucket["limitId"] == nil || bucket["limitId"] is NSNull || bucket["limitId"] as? String == "codex" ? bucket : nil
        }
        let identified = (result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any]
        let usage = parseUsage(identified ?? safeLegacy, planType: planType)
        return (usage, parseCredits(result["rateLimitResetCredits"]))
    }

    private static func parseUsage(_ bucket: [String: Any]?, planType: String?) -> DirectUsageFetchResult {
        let rawPlan = bucket?["planType"] as? String ?? planType
        let hasFiveHourLimit = CodexAccount.hasFiveHourLimit(plan: "", planType: rawPlan)
        var short: UsageLimitWindowSnapshot?
        var weekly: UsageLimitWindowSnapshot?

        for key in ["primary", "secondary"] {
            guard let raw = bucket?[key] as? [String: Any],
                  let usedPercent = integer(raw["usedPercent"]) else { continue }
            let window = UsageLimitWindowSnapshot(
                remainingPercent: 100 - min(100, max(0, usedPercent)),
                resetAt: date(raw["resetsAt"])
            )
            switch integer(raw["windowDurationMins"]) {
            case 300: if hasFiveHourLimit { short = window }
            case 10_080: weekly = window
            case nil:
                if key == "primary", hasFiveHourLimit {
                    short = short ?? window
                } else {
                    weekly = weekly ?? window
                }
            default: break
            }
        }

        guard short != nil || weekly != nil else {
            return .failure("Codex App Server did not report a 5-hour or weekly limit.")
        }
        let empty = UsageLimitWindowSnapshot(remainingPercent: 0, resetAt: nil)
        return .success(DirectUsageSnapshot(
            fiveHour: short ?? empty, weekly: weekly ?? empty, planType: rawPlan,
            fiveHourReported: short != nil, weeklyReported: weekly != nil
        ))
    }

    private static func parseCredits(_ raw: Any?) -> ResetCreditsFetchResult {
        guard let object = raw as? [String: Any],
              let count = integer(object["availableCount"]), count >= 0 else {
            return .failure("Codex App Server did not report reset credits.")
        }
        let rows = object["credits"] as? [[String: Any]] ?? []
        var seenIDs = Set<String>()
        let credits: [ResetCredit] = rows.compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty, seenIDs.insert(id).inserted,
                  row["resetType"] as? String == "codexRateLimits",
                  let status = row["status"] as? String else { return nil }
            return ResetCredit(
                id: id, title: row["title"] as? String ?? "Reset credit",
                resetType: "codexRateLimits", status: status,
                grantedAt: date(row["grantedAt"]), expiresAt: date(row["expiresAt"])
            )
        }
        return .success(ResetCreditsSnapshot(
            availableCount: count, credits: credits, lastUpdatedText: "just now", lastError: nil
        ))
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number as? Int
    }

    private static func date(_ value: Any?) -> Date? {
        guard let timestamp = integer(value), (0..<253_402_300_800).contains(timestamp) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timestamp))
    }
}

private enum CodexAppServerError: LocalizedError {
    case unavailable
    case timedOut
    case protocolFailure
    case unsupported
    case requestFailed
    case loginRequired
    case accountMismatch

    var errorDescription: String? {
        switch self {
        case .unavailable: return "Codex App Server is unavailable. Install or update Codex."
        case .timedOut: return "Codex App Server timed out."
        case .protocolFailure: return "Codex App Server did not complete the local request."
        case .unsupported: return "This Codex version does not support the requested operation."
        case .requestFailed: return "Codex App Server could not complete the request."
        case .loginRequired: return "Sign-in required"
        case .accountMismatch: return "Codex App Server could not verify the active account."
        }
    }
}

private final class CodexAppServerSession {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let ended = DispatchSemaphore(value: 0)
    private let timeout: TimeInterval
    private var received = Data()
    private var nextID = 0

    init(path: String, environment: [String: String], timeout: TimeInterval, directory: URL?) throws {
        self.timeout = timeout
        process.currentDirectoryURL = directory
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let ended = self.ended
        process.terminationHandler = { _ in ended.signal() }
        let writeFD = input.fileHandleForWriting.fileDescriptor
        guard fcntl(writeFD, F_SETNOSIGPIPE, 1) != -1,
              fcntl(writeFD, F_SETFL, O_NONBLOCK) != -1 else {
            throw CodexAppServerError.unavailable
        }
        do {
            try process.run()
        } catch {
            throw CodexAppServerError.unavailable
        }
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning, ended.wait(timeout: .now() + 0.1) == .timedOut {
            process.terminate()
            if ended.wait(timeout: .now() + 0.2) == .timedOut, process.isRunning {
                _ = kill(process.processIdentifier, SIGKILL)
            }
        }
        try? output.fileHandleForReading.close()
    }

    func verify(email: String) throws -> String? {
        let account = try identity()
        guard account.email.caseInsensitiveCompare(email) == .orderedSame else { throw CodexAppServerError.accountMismatch }
        return account.planType
    }

    func identity() throws -> (email: String, planType: String?) {
        let status = try request("account/read", params: ["refreshToken": false])
        if status["account"] is NSNull { throw CodexAppServerError.loginRequired }
        guard let account = status["account"] as? [String: Any],
              account["type"] as? String == "chatgpt",
              let email = account["email"] as? String, !email.isEmpty else {
            throw CodexAppServerError.accountMismatch
        }
        return (email, account["planType"] as? String)
    }

    func request(_ method: String, params: [String: Any]? = nil) throws -> [String: Any] {
        let deadline = DispatchTime.now() + timeout
        let id = nextID
        nextID += 1
        var request: [String: Any] = ["id": id, "method": method]
        request["params"] = params
        try send(request, deadline: deadline)
        while true {
            let line = try readLine(deadline: deadline)
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
                throw CodexAppServerError.protocolFailure
            }
            if let notification = message["method"] as? String {
                if message["id"] != nil { throw CodexAppServerError.protocolFailure }
                if notification == "account/updated",
                   (message["params"] as? [String: Any])?["reason"] as? String != "workspaceRoutingReady" {
                    throw CodexAppServerError.accountMismatch
                }
                continue
            }
            guard message["id"] as? Int == id else { throw CodexAppServerError.protocolFailure }
            if let error = message["error"] as? [String: Any] {
                if error["code"] as? Int == -32601 { throw CodexAppServerError.unsupported }
                let description = (error["message"] as? String ?? "").lowercased()
                if error["code"] as? Int == 401 || description.contains("401 unauthorized") {
                    throw CodexAppServerError.loginRequired
                }
                throw CodexAppServerError.requestFailed
            }
            guard let result = message["result"] as? [String: Any] else { throw CodexAppServerError.protocolFailure }
            return result
        }
    }

    func send(_ message: [String: Any]) throws {
        try send(message, deadline: .now() + timeout)
    }

    private func send(_ message: [String: Any], deadline: DispatchTime) throws {
        let fd = input.fileHandleForWriting.fileDescriptor
        var data = try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
        data.append(10)
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { throw CodexAppServerError.protocolFailure }
            var written = 0
            while written < bytes.count {
                try waitForIO(fd: fd, event: POLLOUT, deadline: deadline)
                let count = write(fd, base.advanced(by: written), bytes.count - written)
                if count == -1, errno == EINTR || errno == EAGAIN { continue }
                guard count > 0 else { throw CodexAppServerError.protocolFailure }
                written += count
            }
        }
    }

    private func readLine(deadline: DispatchTime) throws -> Data {
        let limit = 2 * 1024 * 1024
        let fd = output.fileHandleForReading.fileDescriptor
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { throw CodexAppServerError.timedOut }
            if let end = received.firstIndex(of: 10) {
                let length = received.distance(from: received.startIndex, to: end)
                guard length < limit else { throw CodexAppServerError.protocolFailure }
                let line = Data(received.prefix(upTo: end))
                received.removeFirst(length + 1)
                return line
            }
            guard received.count < limit else { throw CodexAppServerError.protocolFailure }

            try waitForIO(fd: fd, event: POLLIN, deadline: deadline)
            var chunk = [UInt8](repeating: 0, count: 8192)
            let count = read(fd, &chunk, chunk.count)
            if count == -1, errno == EINTR { continue }
            guard count > 0 else { throw CodexAppServerError.protocolFailure }
            received.append(contentsOf: chunk.prefix(count))
        }
    }

    private func waitForIO(fd: Int32, event: Int32, deadline: DispatchTime) throws {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { throw CodexAppServerError.timedOut }
            let remaining = (deadline.uptimeNanoseconds - now) / 1_000_000
            var descriptor = pollfd(fd: fd, events: Int16(event), revents: 0)
            let ready = poll(&descriptor, 1, Int32(clamping: max(1, remaining)))
            if ready == -1, errno == EINTR { continue }
            if ready == 0 { throw CodexAppServerError.timedOut }
            guard ready > 0, descriptor.revents & Int16(event) != 0 else {
                throw CodexAppServerError.protocolFailure
            }
            return
        }
    }
}
